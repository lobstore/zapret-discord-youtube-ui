using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32;

namespace ZapretLauncher;

internal static class Program
{
    private const string Repository = "lobstore/zapret-discord-youtube-ui";
    private const string LatestReleaseApi = "https://api.github.com/repos/" + Repository + "/releases/latest";
    private const string ProductName = "Zapret Control";
    private const string UninstallKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ZapretControl";
    private const string StartupTaskName = "ZapretControlCenter";
    private static readonly string LocalRoot = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ZapretControl");
    private static readonly string LauncherDirectory = Path.Combine(LocalRoot, "Launcher");
    private static readonly string PersistentLauncher = Path.Combine(LauncherDirectory, "ZapretLauncher.exe");
    private static readonly string InstallInfoPath = Path.Combine(LocalRoot, "install.json");
    private static readonly string StartMinimizedFlagPath = Path.Combine(LocalRoot, "start_minimized.enabled");
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    [STAThread]
    private static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        try
        {
            var options = new Arguments(args);

            if (options.Has("--uninstall"))
            {
                if (options.Has("--remove-services"))
                {
                    var removeServices = string.Equals(options.Get("--remove-services"), "true", StringComparison.OrdinalIgnoreCase);
                    var backupSettings = string.Equals(options.Get("--backup-settings"), "true", StringComparison.OrdinalIgnoreCase);
                    if (!IsAdministrator())
                    {
                        var launcher = EnsurePersistentLauncher();
                        if (!TryStartElevated(launcher, "--uninstall --remove-services " + removeServices.ToString().ToLowerInvariant() +
                            " --backup-settings " + backupSettings.ToString().ToLowerInvariant()))
                            throw new InvalidOperationException("Удаление отменено: запрос прав администратора был отклонён.");
                        return;
                    }
                    RunWithProgress(null, "Удаление Zapret Control", progress =>
                    {
                        RunUninstall(removeServices, backupSettings, progress);
                        return Task.CompletedTask;
                    });
                }
                else
                {
                    ShowUninstaller();
                }
                return;
            }

            if (options.Has("--install"))
            {
                RunInstallCommand(options.Get("--path") ?? @"C:\Zapret");
                return;
            }

            if (options.Has("--apply-update"))
            {
                RunApplyUpdateCommand(options.Has("--launch"), options.Has("--background"));
                return;
            }

            if (options.Has("--check-updates") || options.Has("--launch"))
            {
                RunLaunchCommand(options.Has("--launch"), options.Has("--background"));
                return;
            }

            if (TryReadInstallInfo(out _))
            {
                RunLaunchCommand(launchAfterCheck: true, background: false);
                return;
            }

            Application.Run(new InstallerForm());
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                "Не удалось запустить Zapret Control.\n\n" + ex.Message,
                ProductName,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }

    private static void RunInstallCommand(string installPath)
    {
        var launcher = EnsurePersistentLauncher();
        if (!IsAdministrator())
        {
            if (!TryStartElevated(launcher, "--install --path " + Quote(installPath)))
                MessageBox.Show("Установка отменена: для записи файлов в " + installPath + " нужны права администратора.",
                    ProductName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        var installed = false;
        RunWithProgress(null, "Установка Zapret Control", async progress =>
        {
            await InstallOrRepairAsync(installPath, progress);
            installed = true;
        });

        if (installed)
        {
            MessageBox.Show("Zapret Control установлен.\n\nПапка программы: " + installPath,
                ProductName, MessageBoxButtons.OK, MessageBoxIcon.Information);
            StartInstalledUi(background: false);
        }
    }

    private static void RunApplyUpdateCommand(bool launchAfterUpdate, bool background)
    {
        var info = ReadInstallInfoOrThrow();
        var launcher = EnsurePersistentLauncher();
        if (!IsAdministrator())
        {
            if (!TryStartElevated(launcher, "--apply-update" + (launchAfterUpdate ? " --launch" : "") +
                                  (background ? " --background" : "")))
                MessageBox.Show("Обновление отменено: для замены файлов программы нужны права администратора.",
                    ProductName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        var updated = false;
        RunWithProgress(null, "Обновление Zapret Control", async progress =>
        {
            var release = await GetLatestReleaseAsync(progress);
            var current = ReadInstalledVersion(info.InstallPath);
            var remote = ParseVersion(release.TagName);

            if (remote <= current)
            {
                progress.SetStatus("Установлена последняя версия.");
                return;
            }

            await InstallReleaseAsync(info.InstallPath, release, progress, isUpdate: true);
            updated = true;
        });

        if (updated && launchAfterUpdate)
            StartInstalledUi(background);
    }

    private static void RunLaunchCommand(bool launchAfterCheck, bool background)
    {
        if (!TryReadInstallInfo(out var info) || !Directory.Exists(info.InstallPath))
        {
            MessageBox.Show("Программа ещё не установлена или папка установки недоступна. Запустите Zapret-Setup.exe.",
                ProductName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }

        var launchAfterProgress = false;
        var relaunchedElevated = false;

        RunWithProgress(null, "Запуск Zapret Control", async progress =>
        {
            progress.SetStatus("Проверка доступной версии...");
            ReleaseInfo release;
            try
            {
                release = await GetLatestReleaseAsync(progress);
            }
            catch (Exception ex)
            {
                if (launchAfterCheck)
                {
                    var answer = MessageBox.Show(
                        "Не удалось проверить обновления.\n\n" + ex.Message + "\n\nЗапустить установленную версию?",
                        ProductName, MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
                    launchAfterProgress = answer == DialogResult.Yes;
                    return;
                }

                throw;
            }

            var installedVersion = ReadInstalledVersion(info.InstallPath);
            var latestVersion = ParseVersion(release.TagName);

            if (latestVersion > installedVersion)
            {
                var answer = MessageBox.Show(
                    $"Доступно обновление Zapret Control.\n\nУстановлена версия: {installedVersion}\nНовая версия: {latestVersion}\n\n" +
                    "Перед обновлением активная стратегия будет временно остановлена. Установленная служба будет запущена снова после обновления.\n\nУстановить обновление?",
                    ProductName, MessageBoxButtons.YesNo, MessageBoxIcon.Information);

                if (answer == DialogResult.Yes)
                {
                    if (!IsAdministrator())
                    {
                        var launcher = EnsurePersistentLauncher();
                        relaunchedElevated = TryStartElevated(launcher,
                            "--apply-update" + (launchAfterCheck ? " --launch" : "") +
                            (background ? " --background" : ""));
                        if (!relaunchedElevated)
                            MessageBox.Show("Обновление не запущено: запрос прав администратора был отменён.",
                                ProductName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }

                    await InstallReleaseAsync(info.InstallPath, release, progress, isUpdate: true);
                    launchAfterProgress = launchAfterCheck;
                    return;
                }
            }
            else if (!launchAfterCheck)
            {
                MessageBox.Show("Установлена последняя версия Zapret Control (" + installedVersion + ").",
                    ProductName, MessageBoxButtons.OK, MessageBoxIcon.Information);
            }

            launchAfterProgress = launchAfterCheck;
        });

        if (launchAfterProgress && !relaunchedElevated)
            StartInstalledUi(background);
    }

    private static void ShowUninstaller()
    {
        if (!TryReadInstallInfo(out _))
        {
            MessageBox.Show("Запись установленной программы не найдена.", ProductName,
                MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        Application.Run(new UninstallerForm());
    }

    private static async Task InstallOrRepairAsync(string installPath, ProgressForm progress)
    {
        ValidateInstallPath(installPath);
        var launcher = EnsurePersistentLauncher();
        var release = await GetLatestReleaseAsync(progress);
        await InstallReleaseAsync(installPath, release, progress, isUpdate: Directory.Exists(installPath));
        var info = new InstallInfo
        {
            InstallPath = Path.GetFullPath(installPath),
            Version = TrimVersion(release.TagName),
            LauncherPath = launcher,
            InstalledAt = DateTimeOffset.UtcNow
        };
        SaveInstallInfo(info);
        CreateShortcutsAndUninstallEntry(info);
    }

    private static async Task InstallReleaseAsync(string installPath, ReleaseInfo release, ProgressForm progress, bool isUpdate)
    {
        ValidateInstallPath(installPath);
        var fullTarget = Path.GetFullPath(installPath);
        var parent = Path.GetDirectoryName(fullTarget) ?? throw new InvalidOperationException("Некорректная папка установки.");
        Directory.CreateDirectory(parent);

        var assetVersion = TrimVersion(release.TagName);
        var asset = release.Assets.FirstOrDefault(x =>
            string.Equals(x.Name, $"ZapretControl-{assetVersion}.zip", StringComparison.OrdinalIgnoreCase));
        if (asset is null || string.IsNullOrWhiteSpace(asset.BrowserDownloadUrl))
            throw new InvalidOperationException("В релизе отсутствует архив ZapretControl-" + assetVersion + ".zip.");

        if (string.IsNullOrWhiteSpace(asset.Digest) || !asset.Digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("GitHub не предоставил SHA-256 для архива. Установка остановлена для проверки целостности.");

        var workRoot = Path.Combine(Path.GetTempPath(), "ZapretControl-" + Guid.NewGuid().ToString("N"));
        var archivePath = Path.Combine(workRoot, asset.Name);
        var stagePath = Path.Combine(parent, "." + Path.GetFileName(fullTarget) + ".stage-" + Guid.NewGuid().ToString("N"));
        var backupPath = Path.Combine(parent, "." + Path.GetFileName(fullTarget) + ".backup-" + DateTime.Now.ToString("yyyyMMddHHmmss"));
        var preservePath = Path.Combine(workRoot, "preserved");
        var oldServices = new List<string>();
        var targetMoved = false;

        try
        {
            Directory.CreateDirectory(workRoot);
            Directory.CreateDirectory(stagePath);

            progress.SetStatus("Загрузка пакета версии " + assetVersion + "...");
            var downloadProgress = new Progress<double>(value => progress.SetProgress(value));
            await DownloadFileAsync(asset.BrowserDownloadUrl, archivePath, downloadProgress);

            progress.SetStatus("Проверка контрольной суммы SHA-256...");
            var actualHash = await ComputeSha256Async(archivePath);
            var expectedHash = asset.Digest["sha256:".Length..].Trim();
            if (!CryptographicOperations.FixedTimeEquals(
                    Convert.FromHexString(actualHash), Convert.FromHexString(expectedHash)))
                throw new InvalidDataException("Контрольная сумма архива не совпала. Файл не будет установлен.");

            progress.SetStatus("Распаковка файлов и проверка пакета...");
            ExtractZipSafely(archivePath, stagePath);
            ValidatePackage(stagePath);
            EnsureManagedManifest(stagePath);

            if (Directory.Exists(fullTarget))
            {
                progress.SetStatus("Остановка активной стратегии и подготовка обновления...");
                oldServices = PauseZapretRuntime(fullTarget);
                PreserveUserFiles(fullTarget, stagePath, preservePath);
                Directory.Move(fullTarget, backupPath);
                targetMoved = true;
            }

            progress.SetStatus("Установка файлов программы...");
            try
            {
                Directory.Move(stagePath, fullTarget);
                RestoreUserFiles(preservePath, fullTarget);
                File.WriteAllText(Path.Combine(fullTarget, ".launcher-version.txt"),
                    assetVersion + Environment.NewLine, new UTF8Encoding(false));

                var info = TryReadInstallInfo(out var existing) ? existing : new InstallInfo();
                info.InstallPath = fullTarget;
                info.Version = assetVersion;
                info.LauncherPath = EnsurePersistentLauncher();
                info.InstalledAt = DateTimeOffset.UtcNow;
                SaveInstallInfo(info);
                CreateShortcutsAndUninstallEntry(info);
            }
            catch
            {
                if (Directory.Exists(fullTarget))
                    Directory.Delete(fullTarget, recursive: true);
                if (targetMoved && Directory.Exists(backupPath))
                    Directory.Move(backupPath, fullTarget);
                throw;
            }

            if (targetMoved && Directory.Exists(backupPath))
                Directory.Delete(backupPath, recursive: true);

            RestartPreviouslyRunningServices(oldServices);
            progress.SetProgress(100);
            progress.SetStatus(isUpdate
                ? "Обновление завершено. Пользовательские настройки сохранены."
                : "Установка завершена.");
        }
        catch
        {
            if (targetMoved && !Directory.Exists(fullTarget) && Directory.Exists(backupPath))
                Directory.Move(backupPath, fullTarget);
            RestartPreviouslyRunningServices(oldServices);
            throw;
        }
        finally
        {
            TryDeleteDirectory(stagePath);
            TryDeleteDirectory(workRoot);
        }
    }

    private static async Task<ReleaseInfo> GetLatestReleaseAsync(ProgressForm? progress)
    {
        using var client = CreateHttpClient();
        using var response = await client.GetAsync(LatestReleaseApi, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();
        await using var stream = await response.Content.ReadAsStreamAsync();
        var release = await JsonSerializer.DeserializeAsync<ReleaseInfo>(stream);
        if (release is null || string.IsNullOrWhiteSpace(release.TagName) || release.Draft || release.Prerelease)
            throw new InvalidDataException("GitHub не вернул опубликованный стабильный релиз.");
        _ = ParseVersion(release.TagName);
        progress?.SetProgress(0);
        return release;
    }

    private static HttpClient CreateHttpClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromMinutes(15) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Zapret-Control-Launcher/1.0");
        client.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return client;
    }

    private static async Task DownloadFileAsync(string url, string destination, IProgress<double>? progress)
    {
        using var client = CreateHttpClient();
        using var response = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();

        var total = response.Content.Headers.ContentLength ?? -1L;
        await using var input = await response.Content.ReadAsStreamAsync();
        await using var output = new FileStream(destination, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true);
        var buffer = new byte[81920];
        long received = 0;
        int read;
        while ((read = await input.ReadAsync(buffer)) > 0)
        {
            await output.WriteAsync(buffer.AsMemory(0, read));
            received += read;
            if (total > 0)
                progress?.Report(Math.Min(100, received * 100d / total));
        }
        await output.FlushAsync();
    }

    private static async Task<string> ComputeSha256Async(string path)
    {
        await using var stream = File.OpenRead(path);
        using var sha = SHA256.Create();
        var hash = await sha.ComputeHashAsync(stream);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    private static void ExtractZipSafely(string archivePath, string destination)
    {
        var root = Path.GetFullPath(destination) + Path.DirectorySeparatorChar;
        using var archive = ZipFile.OpenRead(archivePath);
        foreach (var entry in archive.Entries)
        {
            var fullPath = Path.GetFullPath(Path.Combine(destination, entry.FullName));
            if (!fullPath.StartsWith(root, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Архив содержит недопустимый путь: " + entry.FullName);
        }
        ZipFile.ExtractToDirectory(archivePath, destination, overwriteFiles: true);
    }

    private static void ValidatePackage(string root)
    {
        var required = new[]
        {
            "service.bat",
            Path.Combine("ui", "ZapretUI.ps1"),
            "bin",
            "lua",
            "lists",
            "utils"
        };
        foreach (var item in required)
        {
            var full = Path.Combine(root, item);
            if (!File.Exists(full) && !Directory.Exists(full))
                throw new InvalidDataException("В пакете отсутствует обязательный компонент: " + item);
        }
    }

    private static void EnsureManagedManifest(string root)
    {
        var manifest = Path.Combine(root, ".zapret-managed-files.txt");
        if (File.Exists(manifest))
            return;

        var files = Directory.GetFiles(root, "*", SearchOption.AllDirectories)
            .Select(path => Path.GetRelativePath(root, path).Replace('\\', '/'))
            .Where(path => !string.Equals(path, ".zapret-managed-files.txt", StringComparison.OrdinalIgnoreCase))
            .OrderBy(path => path, StringComparer.OrdinalIgnoreCase);
        File.WriteAllLines(manifest, files, new UTF8Encoding(false));
    }

    private static void PreserveUserFiles(string oldRoot, string newRoot, string preserveRoot)
    {
        var oldManifestPath = Path.Combine(oldRoot, ".zapret-managed-files.txt");
        var managed = File.Exists(oldManifestPath)
            ? new HashSet<string>(File.ReadAllLines(oldManifestPath).Select(NormalizeRelative), StringComparer.OrdinalIgnoreCase)
            : new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var file in Directory.GetFiles(oldRoot, "*", SearchOption.AllDirectories))
        {
            var relative = Path.GetRelativePath(oldRoot, file);
            var normalized = NormalizeRelative(relative);
            if (string.Equals(normalized, ".zapret-managed-files.txt", StringComparison.OrdinalIgnoreCase))
                continue;

            var isUserSetting = IsUserSetting(relative);
            var isCustomFile = !managed.Contains(normalized) && !File.Exists(Path.Combine(newRoot, relative));
            if (!isUserSetting && !isCustomFile)
                continue;

            var category = isUserSetting ? "settings" : "custom";
            var destination = Path.Combine(preserveRoot, category, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            File.Copy(file, destination, overwrite: true);
        }
    }

    private static bool IsUserSetting(string relative)
    {
        var normalized = NormalizeRelative(relative);
        if (normalized.Equals("lists/ipset-exclude-user.txt", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("lists/list-general-user.txt", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("lists/list-exclude-user.txt", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("lists/ipset-all.txt.backup", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("utils/game_filter.enabled", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("utils/youtube_ws.enabled", StringComparison.OrdinalIgnoreCase) ||
            normalized.Equals("utils/check_updates.enabled", StringComparison.OrdinalIgnoreCase))
            return true;

        if (normalized.StartsWith("utils/", StringComparison.OrdinalIgnoreCase) &&
            normalized.EndsWith(".enabled", StringComparison.OrdinalIgnoreCase))
            return true;

        return normalized.StartsWith("lists/", StringComparison.OrdinalIgnoreCase) &&
               normalized.Contains("user", StringComparison.OrdinalIgnoreCase);
    }

    private static void RestoreUserFiles(string preserveRoot, string destinationRoot)
    {
        if (!Directory.Exists(preserveRoot))
            return;

        var settings = Path.Combine(preserveRoot, "settings");
        if (Directory.Exists(settings))
            CopyDirectory(settings, destinationRoot, overwrite: true);

        var custom = Path.Combine(preserveRoot, "custom");
        if (Directory.Exists(custom))
            CopyDirectory(custom, destinationRoot, overwrite: false);
    }

    private static void CopyDirectory(string source, string destination, bool overwrite)
    {
        foreach (var directory in Directory.GetDirectories(source, "*", SearchOption.AllDirectories))
        {
            var relative = Path.GetRelativePath(source, directory);
            Directory.CreateDirectory(Path.Combine(destination, relative));
        }

        foreach (var file in Directory.GetFiles(source, "*", SearchOption.AllDirectories))
        {
            var relative = Path.GetRelativePath(source, file);
            var target = Path.Combine(destination, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            if (overwrite || !File.Exists(target))
                File.Copy(file, target, overwrite);
        }
    }

    private static List<string> PauseZapretRuntime(string appPath)
    {
        StopZapretUiProcesses(appPath);
        var running = new List<string>();
        foreach (var service in new[] { "zapret", "WinDivert14", "WinDivert" })
        {
            if (IsServiceRunning(service))
            {
                running.Add(service);
                RunSc("stop", service);
                WaitForServiceStopped(service, TimeSpan.FromSeconds(15));
            }
        }

        foreach (var processName in new[] { "winws2", "winws" })
        {
            foreach (var process in Process.GetProcessesByName(processName))
            {
                try { process.Kill(entireProcessTree: true); process.WaitForExit(5000); }
                catch { }
                finally { process.Dispose(); }
            }
        }
        return running;
    }

    private static void StopZapretUiProcesses(string appPath)
    {
        try
        {
            var root = Convert.ToBase64String(Encoding.Unicode.GetBytes(Path.GetFullPath(appPath)));
            var script =
                "$root=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('" + root + "')); " +
                "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | " +
                "Where-Object { $_.CommandLine -and $_.CommandLine.Contains('ZapretUI.ps1') -and $_.CommandLine.Contains($root) } | " +
                "ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }";
            var encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
            using var process = Process.Start(new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + encoded,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            });
            process?.WaitForExit(10000);
        }
        catch { }
    }

    private static void RestartPreviouslyRunningServices(IEnumerable<string> services)
    {
        foreach (var service in services.Where(x => !string.Equals(x, "zapret", StringComparison.OrdinalIgnoreCase)))
            RunSc("start", service);
        if (services.Any(x => string.Equals(x, "zapret", StringComparison.OrdinalIgnoreCase)))
            RunSc("start", "zapret");
    }

    private static bool IsServiceRunning(string service)
    {
        var result = RunProcess("sc.exe", "query " + Quote(service), 5000);
        return result.ExitCode == 0 && result.Output.Contains("RUNNING", StringComparison.OrdinalIgnoreCase);
    }

    private static void WaitForServiceStopped(string service, TimeSpan timeout)
    {
        var end = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < end)
        {
            if (!IsServiceRunning(service))
                return;
            Thread.Sleep(500);
        }
    }

    private static (int ExitCode, string Output) RunSc(string command, string service)
        => RunProcess("sc.exe", command + " " + Quote(service), 15000);

    private static (int ExitCode, string Output) RunProcess(string file, string arguments, int timeoutMs)
    {
        try
        {
            using var process = Process.Start(new ProcessStartInfo
            {
                FileName = file,
                Arguments = arguments,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true
            });
            if (process is null)
                return (-1, "");
            var outputTask = process.StandardOutput.ReadToEndAsync();
            var errorTask = process.StandardError.ReadToEndAsync();
            if (!process.WaitForExit(timeoutMs))
            {
                try { process.Kill(entireProcessTree: true); } catch { }
                return (-1, "Timeout");
            }
            return (process.ExitCode, outputTask.GetAwaiter().GetResult() + errorTask.GetAwaiter().GetResult());
        }
        catch
        {
            return (-1, "");
        }
    }

    private static void StartInstalledUi(bool background)
    {
        var info = ReadInstallInfoOrThrow();
        var script = Path.Combine(info.InstallPath, "ui", "ZapretUI.ps1");
        if (!File.Exists(script))
        {
            MessageBox.Show("Файл интерфейса не найден:\n" + script, ProductName,
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return;
        }

        var powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
            @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(powershell))
            powershell = "powershell.exe";

        var startMinimized = background || File.Exists(StartMinimizedFlagPath);
        var arguments = "-NoProfile -ExecutionPolicy Bypass -STA " +
                        (startMinimized ? "-WindowStyle Hidden " : "") +
                        "-File " + Quote(script) + (startMinimized ? " -Background" : "");
        Process.Start(new ProcessStartInfo
        {
            FileName = powershell,
            Arguments = arguments,
            WorkingDirectory = info.InstallPath,
            UseShellExecute = true
        });
    }

    private static string EnsurePersistentLauncher()
    {
        Directory.CreateDirectory(LauncherDirectory);
        var current = Environment.ProcessPath ?? Assembly.GetExecutingAssembly().Location;
        if (string.IsNullOrWhiteSpace(current) || !File.Exists(current))
            throw new FileNotFoundException("Не удалось определить путь к EXE лаунчера.");

        if (!string.Equals(Path.GetFullPath(current), Path.GetFullPath(PersistentLauncher), StringComparison.OrdinalIgnoreCase))
            File.Copy(current, PersistentLauncher, overwrite: true);

        return PersistentLauncher;
    }

    private static bool TryStartElevated(string executable, string arguments)
    {
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = executable,
                Arguments = arguments,
                UseShellExecute = true,
                Verb = "runas"
            });
            return true;
        }
        catch (System.ComponentModel.Win32Exception ex) when (ex.NativeErrorCode == 1223)
        {
            return false;
        }
    }

    private static bool IsAdministrator()
    {
        using var identity = WindowsIdentity.GetCurrent();
        var principal = new WindowsPrincipal(identity);
        return principal.IsInRole(WindowsBuiltInRole.Administrator);
    }

    private static void ValidateInstallPath(string path)
    {
        if (string.IsNullOrWhiteSpace(path))
            throw new ArgumentException("Укажите папку установки.");

        var full = Path.GetFullPath(path.Trim());
        if (!Path.IsPathRooted(full) || full.Length < 4)
            throw new ArgumentException("Укажите полноценный путь, например C:\\Zapret.");

        var relative = full[3..];
        if (relative.Any(ch => ch > 127 || char.IsWhiteSpace(ch) || "<>|?*\"".Contains(ch)))
            throw new ArgumentException("Для совместимости со штатными BAT-файлами используйте путь без пробелов, кириллицы и специальных символов.\n\nПример: C:\\Zapret");

        var root = Path.GetPathRoot(full);
        if (!string.Equals(full, root, StringComparison.OrdinalIgnoreCase) &&
            full.StartsWith(Environment.GetFolderPath(Environment.SpecialFolder.Windows), StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("Не рекомендуется устанавливать Zapret в системную папку Windows.");
    }

    private static bool TryReadInstallInfo(out InstallInfo info)
    {
        try
        {
            if (File.Exists(InstallInfoPath))
            {
                info = JsonSerializer.Deserialize<InstallInfo>(File.ReadAllText(InstallInfoPath))!;
                if (info is not null && !string.IsNullOrWhiteSpace(info.InstallPath))
                    return true;
            }
        }
        catch { }
        info = new InstallInfo();
        return false;
    }

    private static InstallInfo ReadInstallInfoOrThrow()
    {
        if (!TryReadInstallInfo(out var info))
            throw new InvalidOperationException("Информация об установленной программе не найдена.");
        return info;
    }

    private static void SaveInstallInfo(InstallInfo info)
    {
        Directory.CreateDirectory(LocalRoot);
        File.WriteAllText(InstallInfoPath, JsonSerializer.Serialize(info, JsonOptions), new UTF8Encoding(false));
    }

    private static Version ReadInstalledVersion(string installPath)
    {
        var file = Path.Combine(installPath, ".launcher-version.txt");
        if (File.Exists(file) && Version.TryParse(TrimVersion(File.ReadAllText(file)), out var stored))
            return stored;

        var service = Path.Combine(installPath, "service.bat");
        if (File.Exists(service))
        {
            var text = File.ReadAllText(service);
            var match = System.Text.RegularExpressions.Regex.Match(text, @"(?im)^\s*set\s+""LOCAL_VERSION=([^""]+)""");
            if (match.Success && Version.TryParse(match.Groups[1].Value.Trim(), out var core))
                return core;
        }
        return new Version(0, 0, 0, 0);
    }

    private static Version ParseVersion(string tag)
    {
        var value = TrimVersion(tag);
        if (!Version.TryParse(value, out var version))
            throw new InvalidDataException("Некорректный номер версии релиза: " + tag);
        return version;
    }

    private static string TrimVersion(string value)
        => (value ?? "").Trim().TrimStart('v', 'V');

    private static string NormalizeRelative(string path)
        => path.Replace('\\', '/').TrimStart('/');

    private static string Quote(string value)
        => "\"" + value.Replace("\"", "") + "\"";

    private static void CreateShortcutsAndUninstallEntry(InstallInfo info)
    {
        var startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), ProductName);
        Directory.CreateDirectory(startMenu);
        CreateShortcut(Path.Combine(startMenu, ProductName + ".lnk"), info.LauncherPath, "--launch", info.InstallPath);

        var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        CreateShortcut(Path.Combine(desktop, ProductName + ".lnk"), info.LauncherPath, "--launch", info.InstallPath);

        using var key = Registry.CurrentUser.CreateSubKey(UninstallKeyPath, writable: true);
        key?.SetValue("DisplayName", ProductName);
        key?.SetValue("DisplayVersion", info.Version);
        key?.SetValue("Publisher", "Zapret Control");
        key?.SetValue("InstallLocation", info.InstallPath);
        key?.SetValue("DisplayIcon", info.LauncherPath);
        key?.SetValue("UninstallString", Quote(info.LauncherPath) + " --uninstall");
        key?.SetValue("QuietUninstallString", Quote(info.LauncherPath) + " --uninstall --silent");
        key?.SetValue("NoModify", 1, RegistryValueKind.DWord);
        key?.SetValue("NoRepair", 1, RegistryValueKind.DWord);
    }

    private static void CreateShortcut(string linkPath, string target, string arguments, string workingDirectory)
    {
        var shellType = Type.GetTypeFromProgID("WScript.Shell")
                        ?? throw new InvalidOperationException("Windows Script Host недоступен: не удалось создать ярлык.");
        dynamic shell = Activator.CreateInstance(shellType)!;
        dynamic shortcut = shell.CreateShortcut(linkPath);
        shortcut.TargetPath = target;
        shortcut.Arguments = arguments;
        shortcut.WorkingDirectory = workingDirectory;
        shortcut.Description = ProductName + " — запуск и обновление приложения";
        shortcut.IconLocation = target + ",0";
        shortcut.Save();
        System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut);
        System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);
    }

    private static void RemoveShortcuts()
    {
        var startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), ProductName);
        TryDeleteDirectory(startMenu);
        var desktopLink = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), ProductName + ".lnk");
        TryDeleteFile(desktopLink);
    }

    private static void RunUninstall(bool removeServices, bool backupSettings, ProgressForm progress)
    {
        var info = ReadInstallInfoOrThrow();
        var launcher = EnsurePersistentLauncher();
        if (!IsAdministrator())
        {
            var args = "--uninstall --remove-services " + (removeServices ? "true" : "false") +
                       " --backup-settings " + (backupSettings ? "true" : "false");
            if (!TryStartElevated(launcher, args))
                throw new InvalidOperationException("Удаление отменено: запрос прав администратора был отклонён.");
            progress.SetStatus("Запущен процесс удаления с правами администратора.");
            return;
        }

        progress.SetStatus("Закрытие интерфейса и служб Zapret...");
        StopZapretUiProcesses(info.InstallPath);
        if (removeServices)
        {
            foreach (var name in new[] { "zapret", "WinDivert", "WinDivert14" })
            {
                RunSc("stop", name);
                WaitForServiceStopped(name, TimeSpan.FromSeconds(10));
                RunSc("delete", name);
            }

            foreach (var processName in new[] { "winws2", "winws" })
            {
                foreach (var process in Process.GetProcessesByName(processName))
                {
                    try { process.Kill(entireProcessTree: true); } catch { }
                    finally { process.Dispose(); }
                }
            }
        }

        if (backupSettings && Directory.Exists(info.InstallPath))
        {
            progress.SetStatus("Сохранение пользовательских настроек...");
            var backup = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                "ZapretControl-Backup-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            Directory.CreateDirectory(backup);
            foreach (var folder in new[] { "lists", "utils" })
            {
                var source = Path.Combine(info.InstallPath, folder);
                if (Directory.Exists(source))
                    CopyDirectory(source, Path.Combine(backup, folder), overwrite: true);
            }
            File.WriteAllText(Path.Combine(backup, "README.txt"),
                "Резервная копия пользовательских списков и настроек Zapret Control.\r\n" +
                "Она не содержит исполняемые файлы и драйверы.\r\n", new UTF8Encoding(false));
        }

        progress.SetStatus("Удаление ярлыков и записи Windows...");
        RemoveShortcuts();
        try { using var key = Registry.CurrentUser.OpenSubKey(UninstallKeyPath, writable: true); Registry.CurrentUser.DeleteSubKeyTree(UninstallKeyPath, throwOnMissingSubKey: false); } catch { }
        RunProcess("schtasks.exe", "/Delete /TN " + Quote(StartupTaskName) + " /F", 10000);

        if (removeServices)
        {
            progress.SetStatus("Удаление файлов программы...");
            TryDeleteDirectory(info.InstallPath);
            if (Directory.Exists(info.InstallPath))
                ScheduleDeleteDirectory(info.InstallPath);
        }

        TryDeleteFile(InstallInfoPath);
        progress.SetStatus("Завершение удаления...");
        ScheduleDeleteDirectory(LauncherDirectory);
        if (removeServices)
            MessageBox.Show("Zapret Control удалён. Службы Zapret и WinDivert удалены." +
                            (backupSettings ? "\n\nРезервная копия настроек сохранена в папке «Документы»." : ""),
                ProductName, MessageBoxButtons.OK, MessageBoxIcon.Information);
        else
            MessageBox.Show("Лаунчер удалён. Папка программы оставлена, поскольку вы выбрали сохранение служб Zapret/WinDivert.\n\nУдалить папку вручную можно после удаления служб.",
                ProductName, MessageBoxButtons.OK, MessageBoxIcon.Information);
    }

    private static void ScheduleDeleteDirectory(string path)
    {
        try
        {
            var command = "/c timeout /t 2 /nobreak >nul & rmdir /s /q " + Quote(path);
            Process.Start(new ProcessStartInfo
            {
                FileName = "cmd.exe",
                Arguments = command,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            });
        }
        catch { }
    }

    private static void TryDeleteDirectory(string path)
    {
        try { if (Directory.Exists(path)) Directory.Delete(path, recursive: true); }
        catch { }
    }

    private static void TryDeleteFile(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch { }
    }

    private static void RunWithProgress(Form? owner, string title, Func<ProgressForm, Task> operation)
    {
        using var progress = new ProgressForm(title);
        progress.Shown += async (_, _) =>
        {
            try
            {
                await operation(progress);
            }
            catch (Exception ex)
            {
                MessageBox.Show(progress, "Операция не выполнена.\n\n" + ex.Message,
                    ProductName, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            finally
            {
                progress.Close();
            }
        };
        progress.ShowDialog(owner);
    }

    private sealed class Arguments
    {
        private readonly string[] _args;
        public Arguments(string[] args) => _args = args;
        public bool Has(string key) => _args.Any(x => string.Equals(x, key, StringComparison.OrdinalIgnoreCase));
        public string? Get(string key)
        {
            for (var i = 0; i < _args.Length - 1; i++)
                if (string.Equals(_args[i], key, StringComparison.OrdinalIgnoreCase))
                    return _args[i + 1].Trim('"');
            return null;
        }
    }

    private sealed class InstallInfo
    {
        public string InstallPath { get; set; } = "";
        public string Version { get; set; } = "";
        public string LauncherPath { get; set; } = "";
        public DateTimeOffset InstalledAt { get; set; }
    }

    private sealed class ReleaseInfo
    {
        [JsonPropertyName("tag_name")] public string TagName { get; set; } = "";
        [JsonPropertyName("html_url")] public string HtmlUrl { get; set; } = "";
        [JsonPropertyName("draft")] public bool Draft { get; set; }
        [JsonPropertyName("prerelease")] public bool Prerelease { get; set; }
        [JsonPropertyName("assets")] public List<ReleaseAsset> Assets { get; set; } = new();
    }

    private sealed class ReleaseAsset
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("browser_download_url")] public string BrowserDownloadUrl { get; set; } = "";
        [JsonPropertyName("digest")] public string Digest { get; set; } = "";
    }

    private sealed class InstallerForm : Form
    {
        private readonly TextBox _path = new() { Text = @"C:\Zapret", Dock = DockStyle.Fill };
        private readonly Button _install = new() { Text = "Установить", Width = 126, Height = 36, AutoSize = false };
        private readonly Label _status = new()
        {
            AutoSize = true,
            Text = "Скачает последнюю стабильную версию и распакует все файлы программы.",
            MaximumSize = new Size(480, 0)
        };

        public InstallerForm()
        {
            Text = "Установка Zapret Control";
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96F, 96F);
            ClientSize = new Size(520, 278);
            MinimumSize = new Size(560, 350);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = true;
            Padding = new Padding(0);

            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 6,
                Padding = new Padding(24, 20, 24, 16),
                AutoSize = false
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 36F));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 48F));

            var heading = new Label
            {
                Text = "Zapret Control",
                Font = new Font("Segoe UI", 18, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, 6)
            };
            var description = new Label
            {
                Text = "Установщик загрузит интерфейс, стратегии и необходимые файлы Zapret.",
                AutoSize = true,
                MaximumSize = new Size(480, 0),
                Margin = new Padding(2, 0, 0, 14)
            };
            var pathLabel = new Label
            {
                Text = "Папка установки",
                AutoSize = true,
                Margin = new Padding(2, 0, 0, 5)
            };

            var pathRow = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                Margin = new Padding(0, 0, 0, 12)
            };
            pathRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            pathRow.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 104F));
            _path.Margin = new Padding(0, 0, 8, 0);
            var browse = new Button
            {
                Text = "Обзор…",
                Dock = DockStyle.Fill,
                Height = 32,
                Margin = new Padding(0)
            };
            browse.Click += (_, _) =>
            {
                using var dialog = new FolderBrowserDialog
                {
                    Description = "Выберите папку установки",
                    SelectedPath = _path.Text
                };
                if (dialog.ShowDialog(this) == DialogResult.OK)
                    _path.Text = dialog.SelectedPath;
            };
            pathRow.Controls.Add(_path, 0, 0);
            pathRow.Controls.Add(browse, 1, 0);

            _status.Margin = new Padding(0, 0, 0, 8);

            var actions = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                Padding = new Padding(0, 8, 0, 0),
                Margin = new Padding(0)
            };
            var cancel = new Button { Text = "Закрыть", Width = 96, Height = 36, Margin = new Padding(8, 0, 0, 0) };
            cancel.Click += (_, _) => Close();
            _install.Margin = new Padding(0);
            _install.Click += InstallClicked;
            actions.Controls.Add(cancel);
            actions.Controls.Add(_install);

            layout.Controls.Add(heading, 0, 0);
            layout.Controls.Add(description, 0, 1);
            layout.Controls.Add(pathLabel, 0, 2);
            layout.Controls.Add(pathRow, 0, 3);
            layout.Controls.Add(_status, 0, 4);
            layout.Controls.Add(actions, 0, 5);
            Controls.Add(layout);

            AcceptButton = _install;
            CancelButton = cancel;
        }

        private void InstallClicked(object? sender, EventArgs e)
        {
            try { ValidateInstallPath(_path.Text); }
            catch (Exception ex)
            {
                MessageBox.Show(this, ex.Message, ProductName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            var launcher = EnsurePersistentLauncher();
            if (!IsAdministrator())
            {
                if (TryStartElevated(launcher, "--install --path " + Quote(_path.Text.Trim())))
                    Close();
                else
                    MessageBox.Show(this, "Установка отменена: нужны права администратора.", ProductName,
                        MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            _install.Enabled = false;
            _status.Text = "Подготовка установки...";
            RunWithProgress(this, "Установка Zapret Control", async progress =>
            {
                await InstallOrRepairAsync(_path.Text.Trim(), progress);
            });

            if (TryReadInstallInfo(out _))
            {
                MessageBox.Show(this, "Установка завершена. Созданы ярлыки в меню «Пуск» и на рабочем столе.",
                    ProductName, MessageBoxButtons.OK, MessageBoxIcon.Information);
                Close();
                StartInstalledUi(background: false);
            }
            else
            {
                _install.Enabled = true;
                _status.Text = "Установка не завершена. Проверьте подключение и повторите попытку.";
            }
        }
    }

    private sealed class UninstallerForm : Form
    {
        private readonly CheckBox _removeServices = new()
        {
            Text = "Удалить службы Zapret и драйвер WinDivert",
            Checked = true,
            AutoSize = true,
            MaximumSize = new Size(490, 0),
            Margin = new Padding(0, 4, 0, 8)
        };
        private readonly CheckBox _backup = new()
        {
            Text = "Сохранить пользовательские списки и настройки в «Документы»",
            Checked = true,
            AutoSize = true,
            MaximumSize = new Size(490, 0),
            Margin = new Padding(0, 4, 0, 8)
        };

        public UninstallerForm()
        {
            Text = "Удаление Zapret Control";
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96F, 96F);
            ClientSize = new Size(530, 240);
            MinimumSize = new Size(570, 330);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = true;
            Padding = new Padding(0);

            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 5,
                Padding = new Padding(24, 20, 24, 16),
                AutoSize = false
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 50F));

            var heading = new Label
            {
                Text = "Удалить Zapret Control?",
                Font = new Font("Segoe UI", 15, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, 7)
            };
            var description = new Label
            {
                Text = "Будут удалены лаунчер, ярлыки и запись приложения в Windows.",
                AutoSize = true,
                MaximumSize = new Size(490, 0),
                Margin = new Padding(2, 0, 0, 12)
            };

            var actions = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                Padding = new Padding(0, 8, 0, 0),
                Margin = new Padding(0)
            };
            var remove = new Button { Text = "Удалить", Width = 96, Height = 36, Margin = new Padding(8, 0, 0, 0) };
            var cancel = new Button { Text = "Отмена", Width = 96, Height = 36, Margin = new Padding(0) };
            cancel.Click += (_, _) => Close();
            remove.Click += (_, _) => RemoveClicked();
            actions.Controls.Add(cancel);
            actions.Controls.Add(remove);

            layout.Controls.Add(heading, 0, 0);
            layout.Controls.Add(description, 0, 1);
            layout.Controls.Add(_removeServices, 0, 2);
            layout.Controls.Add(_backup, 0, 3);
            layout.Controls.Add(actions, 0, 4);
            Controls.Add(layout);

            CancelButton = cancel;
        }

        private void RemoveClicked()
        {
            var message = _removeServices.Checked
                ? "Будут удалены службы Zapret и WinDivert, файлы программы и ярлыки. Продолжить?"
                : "Службы останутся установленными. Папка с файлами программы будет сохранена, чтобы не нарушить их работу. Продолжить?";
            if (MessageBox.Show(this, message, ProductName, MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
                return;

            var launcher = EnsurePersistentLauncher();
            if (!IsAdministrator())
            {
                var args = "--uninstall --remove-services " + (_removeServices.Checked ? "true" : "false") +
                           " --backup-settings " + (_backup.Checked ? "true" : "false");
                if (TryStartElevated(launcher, args))
                    Close();
                else
                    MessageBox.Show(this, "Удаление отменено: нужны права администратора.", ProductName,
                        MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            var removeServices = _removeServices.Checked;
            var backupSettings = _backup.Checked;
            Hide();
            RunWithProgress(this, "Удаление Zapret Control", progress =>
            {
                RunUninstall(removeServices, backupSettings, progress);
                return Task.CompletedTask;
            });
            Close();
        }
    }

    private sealed class ProgressForm : Form
    {
        private readonly Label _status = new()
        {
            AutoSize = false,
            Left = 18,
            Top = 18,
            Width = 440,
            Height = 38,
            Text = "Подготовка..."
        };
        private readonly ProgressBar _progress = new()
        {
            Left = 18,
            Top = 65,
            Width = 440,
            Height = 18,
            Style = ProgressBarStyle.Continuous
        };

        public ProgressForm(string title)
        {
            Text = title;
            Width = 495;
            Height = 135;
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            ControlBox = false;
            ShowInTaskbar = true;
            Controls.Add(_status);
            Controls.Add(_progress);
        }

        public void SetStatus(string value)
        {
            if (IsDisposed) return;
            if (InvokeRequired) { BeginInvoke(new Action(() => SetStatus(value))); return; }
            _status.Text = value;
            _status.Refresh();
        }

        public void SetProgress(double value)
        {
            if (IsDisposed) return;
            if (InvokeRequired) { BeginInvoke(new Action(() => SetProgress(value))); return; }
            _progress.Style = ProgressBarStyle.Continuous;
            _progress.Value = Math.Clamp((int)Math.Round(value), 0, 100);
        }
    }
}