param([switch]$Background)

$ErrorActionPreference = 'Stop'

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show('Это приложение предназначено для Windows 10/11.', 'Zapret Control')
    exit 1
}

$script:RootDir = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:UtilsDir = Join-Path $RootDir 'utils'
$script:ListsDir = Join-Path $RootDir 'lists'
$script:GameFlag = Join-Path $UtilsDir 'game_filter.enabled'
$script:YoutubeFlag = Join-Path $UtilsDir 'youtube_ws.enabled'
$script:UpdateFlag = Join-Path $UtilsDir 'check_updates.enabled'
$script:IpSetFile = Join-Path $ListsDir 'ipset-all.txt'
$script:IpSetBackup = Join-Path $ListsDir 'ipset-all.txt.backup'

# The service manager and WinDivert require administrator privileges.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $ps = Join-Path $PSHOME 'powershell.exe'
    $args = '-NoProfile -ExecutionPolicy Bypass -STA -File "' + $PSCommandPath + '"'
    if ($Background) { $args += ' -Background' }
    try {
        Start-Process -FilePath $ps -ArgumentList $args -Verb RunAs -WorkingDirectory $RootDir | Out-Null
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show('Для работы с Zapret нужны права администратора.', 'Zapret Control')
    }
    exit
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not (Test-Path (Join-Path $RootDir 'service.bat'))) {
    [System.Windows.MessageBox]::Show('Не найден service.bat. Поместите папку ui внутрь папки Zapret.', 'Zapret Control', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    exit 1
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Zapret Control" Height="850" Width="1280" MinHeight="720" MinWidth="1040"
        WindowStartupLocation="CenterScreen" Background="#0A111A" Foreground="#EAF2F8"
        FontFamily="Segoe UI" ResizeMode="CanResize">
    <Window.Resources>
        <Style TargetType="{x:Type Button}">
            <Setter Property="Foreground" Value="#EAF2F8"/>
            <Setter Property="Background" Value="#1B2C3B"/>
            <Setter Property="BorderBrush" Value="#2C4255"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,10"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="ButtonBorder" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
                                              VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.84"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.68"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ButtonBorder" Property="Opacity" Value="0.38"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrimaryButton" TargetType="{x:Type Button}" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#1A827F"/>
            <Setter Property="BorderBrush" Value="#27A9A1"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
        </Style>
        <Style x:Key="SubtleButton" TargetType="{x:Type Button}" BasedOn="{StaticResource {x:Type Button}}">
            <Setter Property="Background" Value="#122130"/>
            <Setter Property="BorderBrush" Value="#23384A"/>
            <Setter Property="Foreground" Value="#B8C8D6"/>
        </Style>
        <Style TargetType="{x:Type ComboBox}">
            <Setter Property="Foreground" Value="#EAF2F8"/>
            <Setter Property="Background" Value="#152535"/>
            <Setter Property="BorderBrush" Value="#31485B"/>
            <Setter Property="Padding" Value="9,7"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="MinHeight" Value="38"/>
            <Setter Property="SnapsToDevicePixels" Value="True"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ComboBox}">
                        <Grid>
                            <Border x:Name="ComboChrome" Background="{TemplateBinding Background}"
                                    BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8"/>
                            <ToggleButton x:Name="DropDownToggle" HorizontalAlignment="Stretch"
                                          Focusable="False" Background="Transparent" BorderThickness="0"
                                          ClickMode="Press"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="{x:Type ToggleButton}">
                                        <Border Background="Transparent">
                                            <Path Data="M 0 0 L 4 4 L 8 0 Z" Width="8" Height="4"
                                                  Fill="#8FA7B8" Stretch="Fill"
                                                  HorizontalAlignment="Right" VerticalAlignment="Center"
                                                  Margin="0,0,14,0"/>
                                        </Border>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter Margin="12,0,38,0" VerticalAlignment="Center"
                                              HorizontalAlignment="Left" IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"/>
                            <Popup x:Name="PART_Popup" Placement="Bottom"
                                   IsOpen="{TemplateBinding IsDropDownOpen}"
                                   AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="#152535" BorderBrush="#31485B" BorderThickness="1"
                                        CornerRadius="8" Margin="0,5,0,0"
                                        MinWidth="{TemplateBinding ActualWidth}">
                                    <ScrollViewer MaxHeight="240" SnapsToDevicePixels="True"
                                                  VerticalScrollBarVisibility="Hidden"
                                                  HorizontalScrollBarVisibility="Disabled">
                                        <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
                                    </ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="ComboChrome" Property="BorderBrush" Value="#4C7887"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocusWithin" Value="True">
                                <Setter TargetName="ComboChrome" Property="BorderBrush" Value="#42BDB2"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ComboChrome" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="{x:Type ComboBoxItem}">
            <Setter Property="Foreground" Value="#EAF2F8"/>
            <Setter Property="Background" Value="#152535"/>
            <Setter Property="Padding" Value="10,8"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ComboBoxItem}">
                        <Border x:Name="ItemChrome" Background="{TemplateBinding Background}"
                                CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter VerticalAlignment="Center"
                                              HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="ItemChrome" Property="Background" Value="#203D50"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="ItemChrome" Property="Background" Value="#1A827F"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="ItemChrome" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid>
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="238"/>
            <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <Border Grid.Column="0" Background="#0E1925" BorderBrush="#1D2D3D" BorderThickness="0,0,1,0">
            <DockPanel Margin="22,26,22,22">
                <StackPanel DockPanel.Dock="Top">
                    <StackPanel Orientation="Horizontal" Margin="2,2,0,30">
                        <Border Width="38" Height="38" CornerRadius="12" Background="#153B42" VerticalAlignment="Center">
                            <TextBlock Text="Z" Foreground="#69E0D3" FontSize="23" FontWeight="Bold"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
                            <TextBlock Text="ZAPRET" FontSize="17" FontWeight="Bold" Foreground="#F1F6FA"/>
                            <TextBlock Text="CONTROL CENTER" FontSize="9" Foreground="#6F879B" FontWeight="SemiBold"/>
                        </StackPanel>
                    </StackPanel>
                    <TextBlock Text="РАЗДЕЛЫ" FontSize="10" FontWeight="Bold" Foreground="#61788D" Margin="4,0,0,12"/>
                    <Button x:Name="NavHome" Content="Обзор" ToolTip="Сводка состояния Zapret, выбор стратегии и основные действия." HorizontalContentAlignment="Left" Background="#17313A" BorderBrush="#25535A" Margin="0,0,0,7"/>
                    <Button x:Name="NavSettings" Content="Настройки" ToolTip="Перейти к фильтрам, обновлениям и параметрам автозапуска." HorizontalContentAlignment="Left" Style="{StaticResource SubtleButton}" Margin="0,0,0,7"/>
                    <Button x:Name="NavLogs" Content="Журнал событий" ToolTip="История действий приложения, проверок и ошибок." HorizontalContentAlignment="Left" Style="{StaticResource SubtleButton}" Margin="0,0,0,7"/>
                    <Border Height="1" Background="#203243" Margin="0,22,0,20"/>
                    <TextBlock Text="БЫСТРЫЕ ДЕЙСТВИЯ" FontSize="10" FontWeight="Bold" Foreground="#61788D" Margin="4,0,0,12"/>
                    <Button x:Name="SidebarService" Content="Открыть service.bat" ToolTip="Открыть штатное меню проекта: установка и удаление службы, обслуживание и другие команды." HorizontalContentAlignment="Left" Style="{StaticResource SubtleButton}" Margin="0,0,0,7"/>
                    <Button x:Name="SidebarFolder" Content="Папка Zapret" ToolTip="Открыть папку проекта в Проводнике Windows." HorizontalContentAlignment="Left" Style="{StaticResource SubtleButton}" Margin="0,0,0,7"/>
                </StackPanel>
                <StackPanel DockPanel.Dock="Bottom">
                    <Border Background="#122332" CornerRadius="12" Padding="12" Margin="0,0,0,12">
                        <StackPanel>
                            <TextBlock Text="ПРАВА ДОСТУПА" FontSize="9" Foreground="#71899D" FontWeight="Bold"/>
                            <TextBlock Text="Администратор" FontSize="13" Foreground="#8FE0D5" FontWeight="SemiBold" Margin="0,5,0,0"/>
                            <TextBlock Text="Нужны для управления службой и драйвером" FontSize="10" Foreground="#8297A9" TextWrapping="Wrap" Margin="0,3,0,0"/>
                        </StackPanel>
                    </Border>
                    <TextBlock Text="UI для Flowseal Zapret" FontSize="10" Foreground="#64798B"/>
                    <TextBlock Text="Работает поверх штатных скриптов" FontSize="10" Foreground="#64798B" Margin="0,3,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>
        <Grid Grid.Column="1" Margin="32,25,32,24">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <Grid Grid.Row="0" Margin="0,0,0,23">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel>
                    <TextBlock Text="ПАНЕЛЬ УПРАВЛЕНИЯ" FontSize="10" FontWeight="Bold" Foreground="#68CFC4"/>
                    <TextBlock Text="Управление Zapret" FontSize="27" FontWeight="Bold" Foreground="#F2F6FA" Margin="0,4,0,0"/>
                    <TextBlock Text="Статус, стратегии и параметры сетевого фильтра" FontSize="12" Foreground="#8095A8" Margin="0,4,0,0"/>
                </StackPanel>
                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <Border x:Name="HeaderStatus" Background="#263340" CornerRadius="18" Padding="13,8" VerticalAlignment="Center">
                        <StackPanel Orientation="Horizontal">
                            <Ellipse x:Name="HeaderDot" Width="7" Height="7" Fill="#E3B76A" Margin="0,0,8,0" VerticalAlignment="Center"/>
                            <TextBlock x:Name="HeaderStatusText" Text="Проверка..." FontSize="11" FontWeight="SemiBold" Foreground="#D6E0E8"/>
                        </StackPanel>
                    </Border>
                    <Button x:Name="RefreshButton" Content="Обновить" ToolTip="Повторно проверить состояние службы zapret, процесса winws2.exe и драйвера WinDivert." Style="{StaticResource SubtleButton}" Margin="10,0,0,0"/>
                </StackPanel>
            </Grid>
            <ScrollViewer x:Name="MainScroll" Grid.Row="1" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="ContentStack">
                    <Border Background="#122534" BorderBrush="#254253" BorderThickness="1" CornerRadius="18" Padding="22" Margin="0,0,0,17">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <StackPanel VerticalAlignment="Center">
                                <TextBlock Text="СОСТОЯНИЕ СИСТЕМЫ" Foreground="#7C9AAE" FontSize="10" FontWeight="Bold"/>
                                <TextBlock x:Name="StatusHeadline" Text="Проверяем состояние..." Foreground="#F3F7FA" FontSize="23" FontWeight="Bold" Margin="0,8,0,0"/>
                                <TextBlock x:Name="StatusDescription" Text="Получаем сведения о службе и процессе winws2.exe" Foreground="#9BB0C0" FontSize="12" Margin="0,5,20,0" TextWrapping="Wrap"/>
                            </StackPanel>
                            <Border Grid.Column="1" x:Name="StatusTag" Background="#263340" CornerRadius="12" Padding="15,10" VerticalAlignment="Center">
                                <TextBlock x:Name="StatusTagText" Text="ОЖИДАНИЕ" Foreground="#DDE7EE" FontSize="10" FontWeight="Bold"/>
                            </Border>
                        </Grid>
                    </Border>
                    <Grid Margin="0,0,0,17">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Border Grid.Column="0" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="13" Padding="15" Margin="0,0,8,0">
                            <StackPanel>
                                <TextBlock Text="СЛУЖБА ZAPRET" Foreground="#71899D" FontSize="9" FontWeight="Bold"/>
                                <TextBlock x:Name="ServiceValue" Text="—" Foreground="#EAF2F8" FontSize="16" FontWeight="SemiBold" Margin="0,7,0,0"/>
                            </StackPanel>
                        </Border>
                        <Border Grid.Column="1" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="13" Padding="15" Margin="4,0">
                            <StackPanel>
                                <TextBlock Text="WINWS2.EXE" Foreground="#71899D" FontSize="9" FontWeight="Bold"/>
                                <TextBlock x:Name="ProcessValue" Text="—" Foreground="#EAF2F8" FontSize="16" FontWeight="SemiBold" Margin="0,7,0,0"/>
                            </StackPanel>
                        </Border>
                        <Border Grid.Column="2" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="13" Padding="15" Margin="4,0">
                            <StackPanel>
                                <TextBlock Text="WINDIVERT" Foreground="#71899D" FontSize="9" FontWeight="Bold"/>
                                <TextBlock x:Name="DriverValue" Text="—" Foreground="#EAF2F8" FontSize="16" FontWeight="SemiBold" Margin="0,7,0,0"/>
                            </StackPanel>
                        </Border>
                        <Border Grid.Column="3" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="13" Padding="15" Margin="8,0,0,0">
                            <StackPanel>
                                <TextBlock Text="СТРАТЕГИЯ АВТОЗАПУСКА" Foreground="#71899D" FontSize="9" FontWeight="Bold"/>
                                <TextBlock x:Name="StrategyValue" Text="Не выбрана" Foreground="#EAF2F8" FontSize="13" FontWeight="SemiBold" Margin="0,7,0,0" TextTrimming="CharacterEllipsis"/>
                            </StackPanel>
                        </Border>
                    </Grid>
                    <Grid Margin="0,0,0,17">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="1.12*"/>
                            <ColumnDefinition Width="0.88*"/>
                        </Grid.ColumnDefinitions>
                        <Border x:Name="StrategyCard" Grid.Column="0" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="16" Padding="20" Margin="0,0,8,0">
                            <StackPanel>
                                <TextBlock Text="ЗАПУСК СТРАТЕГИИ" Foreground="#EAF2F8" FontSize="15" FontWeight="Bold"/>
                                <TextBlock Text="Выберите BAT-файл из корня проекта. Для проверки можно запускать стратегию вручную." Foreground="#8299AC" FontSize="11" TextWrapping="Wrap" Margin="0,6,0,14"/>
                                <ComboBox x:Name="StrategyCombo" Height="40" ToolTip="Выберите BAT-файл стратегии из корневой папки проекта. Он будет запущен вручную."/>
                                <TextBlock x:Name="StrategyHint" Text="Скрипт будет запущен с правами администратора." Foreground="#71899D" FontSize="10" TextWrapping="Wrap" Margin="0,8,0,15"/>
                                <StackPanel Orientation="Horizontal">
                                    <Button x:Name="LaunchButton" Content="Запустить стратегию" ToolTip="Запустить выбранный BAT-файл стратегии. Для установки постоянного запуска службы откройте меню службы." Style="{StaticResource PrimaryButton}" Margin="0,0,8,0"/>
                                    <Button x:Name="StopButton" Content="Остановить" ToolTip="Остановить службу zapret и процессы winws/winws2. Активные подключения через обход могут прерваться." Background="#42252B" BorderBrush="#6E3840"/>
                                </StackPanel>
                            </StackPanel>
                        </Border>
                        <Border x:Name="SettingsCard" Grid.Column="1" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="16" Padding="20" Margin="8,0,0,0">
                            <StackPanel>
                                <TextBlock Text="БЫСТРЫЕ НАСТРОЙКИ" Foreground="#EAF2F8" FontSize="15" FontWeight="Bold"/>
                                <TextBlock Text="Изменения записываются в штатные файлы конфигурации." Foreground="#8299AC" FontSize="11" TextWrapping="Wrap" Margin="0,6,0,14"/>
                                <TextBlock Text="GAME FILTER" Foreground="#7590A5" FontSize="9" FontWeight="Bold" Margin="0,0,0,5"/>
                                <Grid>
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <ComboBox x:Name="GameModeCombo" Grid.Column="0" Height="38" ToolTip="Выберите, для каких протоколов применять Game Filter. После изменения перезапустите стратегию.">
                                        <ComboBoxItem Content="Выключен" Tag="disabled" ToolTip="Эффект: дополнительные правила Game Filter для игровых портов не применяются; остальные правила стратегии продолжают работать."/>
                                        <ComboBoxItem Content="TCP и UDP" Tag="all" ToolTip="Эффект: дополнительные правила Game Filter обрабатывают игровые соединения и по TCP, и по UDP в заданных диапазонах портов."/>
                                        <ComboBoxItem Content="Только TCP" Tag="tcp" ToolTip="Эффект: Game Filter обрабатывает только TCP-порты; UDP-трафик этим фильтром не затрагивается."/>
                                        <ComboBoxItem Content="Только UDP" Tag="udp" ToolTip="Эффект: Game Filter обрабатывает только UDP-порты; TCP-трафик этим фильтром не затрагивается."/>
                                    </ComboBox>
                                    <Button x:Name="SaveGameButton" Grid.Column="1" Content="Применить" ToolTip="Сохранить выбранный режим Game Filter в файл настроек." Style="{StaticResource SubtleButton}" Margin="8,0,0,0" Padding="11,8"/>
                                </Grid>
                                <TextBlock x:Name="GameModeHint" Text="Здесь появится эффект выбранного режима Game Filter." Foreground="#8299AC" FontSize="10" TextWrapping="Wrap" Margin="0,6,0,0"/>
                                <Grid Margin="0,13,0,0">
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <StackPanel>
                                        <TextBlock Text="IPSET FILTER" Foreground="#7590A5" FontSize="9" FontWeight="Bold"/>
                                        <TextBlock x:Name="IpSetValue" Text="Загружается..." Foreground="#DCE6ED" FontSize="12" FontWeight="SemiBold" Margin="0,4,0,0"/>
                                    </StackPanel>
                                    <Button x:Name="IpSetButton" Grid.Column="1" Content="Переключить" ToolTip="Переключает IPSet между загруженным списком, режимом none и режимом any. Исходный список сохраняется в резервной копии." Style="{StaticResource SubtleButton}" VerticalAlignment="Bottom" Padding="11,8"/>
                                </Grid>
                                <TextBlock x:Name="IpSetHint" Text="Здесь появится эффект текущего режима IPSet." Foreground="#8299AC" FontSize="10" TextWrapping="Wrap" Margin="0,6,0,0"/>
                                <TextBlock Text="YOUTUBE WS" Foreground="#7590A5" FontSize="9" FontWeight="Bold" Margin="0,14,0,5"/>
                                <Grid>
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                    <ComboBox x:Name="YoutubeCombo" Grid.Column="0" Height="38" ToolTip="Выберите режим обработки WebSocket для YouTube. После изменения перезапустите стратегию.">
                                        <ComboBoxItem Content="Отключено" Tag="disabled" ToolTip="Эффект: дополнительный профиль для соединений с googlevideo.com выключен; остальные правила стратегии остаются активны."/>
                                        <ComboBoxItem Content="WS Fake" Tag="ws-fake" ToolTip="Эффект: профиль googlevideo.com использует Fake-последовательности и MultiDisorder для начального TLS-запроса. Может помочь при проблемах с загрузкой видео."/>
                                        <ComboBoxItem Content="WS Disorder" Tag="ws-disorder" ToolTip="Эффект: профиль googlevideo.com использует вариант MultiDisorder для изменения обработки фрагментов начального TLS-запроса."/>
                                        <ComboBoxItem Content="WS Disorder 2" Tag="ws-disorder2" ToolTip="Эффект: профиль googlevideo.com использует альтернативный вариант MultiDisorder с другими точками обработки TLS-запроса."/>
                                    </ComboBox>
                                    <Button x:Name="SaveYoutubeButton" Grid.Column="1" Content="Сохранить" ToolTip="Сохранить выбранный режим YouTube WS в файл настроек." Style="{StaticResource SubtleButton}" Margin="8,0,0,0" Padding="11,8"/>
                                </Grid>
                                <TextBlock x:Name="YoutubeHint" Text="Здесь появится эффект выбранного профиля YouTube WS." Foreground="#8299AC" FontSize="10" TextWrapping="Wrap" Margin="0,6,0,0"/>
                                <Button x:Name="AutoUpdateButton" Content="Фоновая проверка обновлений: —" ToolTip="Включить или выключить автоматическую проверку релизов GitHub при запуске и затем каждые 30 минут. При обнаружении новой версии появится уведомление." Style="{StaticResource SubtleButton}" HorizontalContentAlignment="Left" Margin="0,14,0,0"/>
                                <Button x:Name="StartMinimizedButton" Content="Сворачивать в трей при запуске: выключено" ToolTip="При включении главное окно не будет появляться на экране при запуске программы. Она останется доступна через значок Zap в системном трее. Этот параметр также применяется к автозапуску Windows." Style="{StaticResource SubtleButton}" HorizontalContentAlignment="Left" Margin="0,8,0,0"/>
                                <Grid Margin="0,8,0,0">
                                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                    <Button x:Name="CheckNowButton" Grid.Column="0" Content="Проверить сейчас" ToolTip="Немедленно сравнить установленную версию с последним релизом GitHub." Style="{StaticResource SubtleButton}" Margin="0,0,4,0"/>
                                    <Button x:Name="StartupButton" Grid.Column="1" Content="Автозапуск: выключен" ToolTip="Добавить или удалить задачу Планировщика Windows. При включении приложение запускается после входа в Windows и скрывается в системный трей." Style="{StaticResource SubtleButton}" Margin="4,0,0,0"/>
                                </Grid>
                                <TextBlock Text="Закрытие окна сворачивает программу в системный трей. Для полного выхода используйте меню значка Zapret." Foreground="#8299AC" FontSize="10" TextWrapping="Wrap" Margin="0,10,0,0"/>
                                <TextBlock Text="После смены параметров перезапустите стратегию или переустановите службу." Foreground="#C5A978" FontSize="10" TextWrapping="Wrap" Margin="0,8,0,0"/>
                            </StackPanel>
                        </Border>
                    </Grid>
                    <Border x:Name="ManagementCard" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="16" Padding="20" Margin="0,0,0,17">
                        <StackPanel>
                            <TextBlock Text="ИНСТРУМЕНТЫ И СЛУЖБЫ" Foreground="#EAF2F8" FontSize="15" FontWeight="Bold"/>
                            <TextBlock Text="Расширенные операции выполняются штатными инструментами проекта." Foreground="#8299AC" FontSize="11" Margin="0,6,0,14"/>
                            <WrapPanel>
                                <Button x:Name="ServiceButton" Content="Меню службы" ToolTip="Открыть оригинальное меню service.bat для установки, удаления и управления службой Zapret." Style="{StaticResource PrimaryButton}" Margin="0,0,8,8"/>
                                <Button x:Name="DiagnosticsButton" Content="Диагностика" ToolTip="Открыть меню service.bat. В нём выберите пункт 12 — Run Diagnostics." Style="{StaticResource SubtleButton}" Margin="0,0,8,8"/>
                                <Button x:Name="TestsButton" Content="Тест стратегий" ToolTip="Запустить штатный скрипт проверки стратегий в отдельном окне PowerShell." Style="{StaticResource SubtleButton}" Margin="0,0,8,8"/>
                                <Button x:Name="OpenFolderButton" Content="Открыть папку" ToolTip="Открыть корневую папку проекта в Проводнике Windows." Style="{StaticResource SubtleButton}" Margin="0,0,8,8"/>
                            </WrapPanel>
                            <TextBlock Text="В меню службы доступны установка/удаление автозапуска, проверка состояния, обновление IPSet и hosts." Foreground="#71899D" FontSize="10" TextWrapping="Wrap" Margin="0,3,0,0"/>
                        </StackPanel>
                    </Border>
                    <Border x:Name="LogCard" Background="#111E2A" BorderBrush="#223647" BorderThickness="1" CornerRadius="16" Padding="20" Margin="0,0,0,18">
                        <DockPanel>
                            <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,12">
                                <TextBlock Text="ЖУРНАЛ СОБЫТИЙ" Foreground="#EAF2F8" FontSize="15" FontWeight="Bold"/>
                                <Button x:Name="ClearLogButton" Content="Очистить" ToolTip="Очистить список событий в окне. Файлы проекта и настройки не затрагиваются." Style="{StaticResource SubtleButton}" Padding="9,5" Margin="12,-4,0,0"/>
                            </StackPanel>
                            <ListBox x:Name="LogList" Background="#0D1822" BorderThickness="0" Foreground="#B6C7D4" FontSize="11"
                                     Padding="10" MaxHeight="190" ScrollViewer.VerticalScrollBarVisibility="Hidden" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                                <ListBox.ItemContainerStyle>
                                    <Style TargetType="{x:Type ListBoxItem}">
                                        <Setter Property="Padding" Value="3,4"/>
                                        <Setter Property="Background" Value="Transparent"/>
                                        <Setter Property="BorderThickness" Value="0"/>
                                    </Style>
                                </ListBox.ItemContainerStyle>
                            </ListBox>
                        </DockPanel>
                    </Border>
                    <TextBlock Text="Zapret Control — графическая оболочка. Оригинальные стратегии, service.bat и диагностические скрипты не изменяются."
                               Foreground="#5F7487" FontSize="10" TextWrapping="Wrap" Margin="2,0,0,14"/>
                </StackPanel>
            </ScrollViewer>
        </Grid>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)
$names = @(
    'HeaderStatus','HeaderDot','HeaderStatusText','RefreshButton','StatusHeadline','StatusDescription','StatusTag','StatusTagText',
    'ServiceValue','ProcessValue','DriverValue','StrategyValue','StrategyCombo','StrategyHint','LaunchButton','StopButton',
    'GameModeCombo','GameModeHint','SaveGameButton','IpSetValue','IpSetButton','IpSetHint','YoutubeCombo','YoutubeHint','SaveYoutubeButton','AutoUpdateButton','StartMinimizedButton','CheckNowButton','StartupButton',
    'ServiceButton','DiagnosticsButton','TestsButton','OpenFolderButton','LogList','ClearLogButton',
    'NavHome','NavSettings','NavLogs','SidebarService','SidebarFolder','MainScroll'
)
foreach ($name in $names) { Set-Variable -Name $name -Value $window.FindName($name) -Scope Script }

function Write-Log {
    param([string]$Message)
    $LogList.Items.Insert(0, ('{0:HH:mm:ss}  {1}' -f (Get-Date), $Message))
    while ($LogList.Items.Count -gt 100) { $LogList.Items.RemoveAt($LogList.Items.Count - 1) }
}

function Read-GameSettings {
    $mode = 'disabled'
    $tcp = '1024-65535'
    $udp = '1024-65535'
    if (Test-Path $GameFlag) {
        foreach ($line in [IO.File]::ReadAllLines($GameFlag)) {
            if ($line -match '^mode=(.+)$') { $mode = $matches[1].Trim().ToLowerInvariant() }
            elseif ($line -match '^tcp=(.*)$') { $tcp = $matches[1].Trim() }
            elseif ($line -match '^udp=(.*)$') { $udp = $matches[1].Trim() }
            elseif ($line -eq 'all') { $mode = 'all' }
            elseif ($line -eq 'tcp') { $mode = 'tcp' }
            elseif ($line -eq 'udp') { $mode = 'udp' }
        }
    }
    if ($mode -notin @('disabled','all','tcp','udp')) { $mode = 'disabled' }
    [pscustomobject]@{ Mode = $mode; Tcp = $tcp; Udp = $udp }
}

function Save-GameMode {
    param([string]$Mode)
    $settings = Read-GameSettings
    if ($Mode -notin @('disabled','all','tcp','udp')) { throw 'Неизвестный режим Game Filter.' }
    if (-not (Test-Path $UtilsDir)) { New-Item -ItemType Directory -Path $UtilsDir -Force | Out-Null }
    $newline = [Environment]::NewLine
    $content = "mode=$Mode" + $newline + "tcp=$($settings.Tcp)" + $newline + "udp=$($settings.Udp)" + $newline
    [IO.File]::WriteAllText($GameFlag, $content, [Text.Encoding]::ASCII)
}

function Get-IpSetMode {
    if (-not (Test-Path $IpSetFile)) { return 'none' }
    $raw = [IO.File]::ReadAllText($IpSetFile)
    if ([string]::IsNullOrWhiteSpace($raw)) { return 'any' }
    if ($raw -match '203\.0\.113\.113/32') { return 'none' }
    return 'loaded'
}

function Get-IpSetLabel {
    param([string]$Mode)
    switch ($Mode) {
        'loaded' { 'Список IP загружен' }
        'none' { 'Фильтр отключён (none)' }
        'any' { 'Фильтр для всех IP (any)' }
        default { 'Неизвестный режим' }
    }
}

function Switch-IpSetMode {
    $mode = Get-IpSetMode
    if (-not (Test-Path $ListsDir)) { New-Item -ItemType Directory -Path $ListsDir -Force | Out-Null }
    switch ($mode) {
        'loaded' {
            if (Test-Path $IpSetBackup) { Remove-Item $IpSetBackup -Force }
            Move-Item -LiteralPath $IpSetFile -Destination $IpSetBackup -Force
            [IO.File]::WriteAllText($IpSetFile, "203.0.113.113/32" + [Environment]::NewLine, [Text.Encoding]::ASCII)
            Write-Log 'IPSet переключён в режим none.'
        }
        'none' {
            [IO.File]::WriteAllText($IpSetFile, '', [Text.Encoding]::ASCII)
            Write-Log 'IPSet переключён в режим any.'
        }
        'any' {
            if (-not (Test-Path $IpSetBackup)) { throw 'Резервная копия IPSet не найдена. Сначала обновите список через меню службы.' }
            Copy-Item -LiteralPath $IpSetBackup -Destination $IpSetFile -Force
            Write-Log 'IPSet восстановлен из резервной копии.'
        }
    }
}

function Get-YoutubeMode {
    if (-not (Test-Path $YoutubeFlag)) { return 'ws-disorder' }
    $line = Get-Content -LiteralPath $YoutubeFlag -ErrorAction SilentlyContinue | Where-Object { $_ -match '^mode=' } | Select-Object -First 1
    if ($line -match '^mode=([a-z0-9-]+)$') { return $matches[1] }
    return 'ws-disorder'
}

function Save-YoutubeMode {
    param([string]$Mode)
    if ($Mode -notin @('disabled','ws-fake','ws-disorder','ws-disorder2')) { throw 'Неизвестный режим YouTube WS.' }
    if (-not (Test-Path $UtilsDir)) { New-Item -ItemType Directory -Path $UtilsDir -Force | Out-Null }
    [IO.File]::WriteAllText($YoutubeFlag, "mode=$Mode" + [Environment]::NewLine, [Text.Encoding]::ASCII)
}

function Set-ComboSelection {
    param($Combo, [string]$Value)
    foreach ($item in $Combo.Items) {
        if ($item.Tag -eq $Value) { $Combo.SelectedItem = $item; return }
    }
    $Combo.SelectedIndex = 0
}

function Update-SettingsHints {
    $game = Read-GameSettings
    switch ([string]$GameModeCombo.SelectedValue) {
        'all' {
            $GameModeHint.Text = "Эффект: Game Filter будет обрабатывать TCP-порты $($game.Tcp) и UDP-порты $($game.Udp). Это может помочь играм и приложениям, использующим оба протокола. Нажмите «Применить» и перезапустите стратегию."
        }
        'tcp' {
            $GameModeHint.Text = "Эффект: Game Filter будет обрабатывать только TCP-порты $($game.Tcp). UDP-трафик останется вне этого фильтра. Нажмите «Применить» и перезапустите стратегию."
        }
        'udp' {
            $GameModeHint.Text = "Эффект: Game Filter будет обрабатывать только UDP-порты $($game.Udp). TCP-трафик останется вне этого фильтра. Нажмите «Применить» и перезапустите стратегию."
        }
        default {
            $GameModeHint.Text = 'Эффект: дополнительные правила Game Filter для игровых портов не применяются. Остальные правила выбранной стратегии продолжают действовать. Нажмите «Применить» и перезапустите стратегию.'
        }
    }

    $ipMode = Get-IpSetMode
    switch ($ipMode) {
        'loaded' {
            $IpSetHint.Text = 'Сейчас loaded: IPSet-правила применяются только к адресам из ipset-all.txt. Следующее нажатие переключит режим на none и отключит совпадения по IP-списку. После смены перезапустите стратегию.'
            $IpSetButton.ToolTip = 'Следующее нажатие выберет none: IPSet-правила перестанут совпадать с IP-адресами из списка. Доменные правила продолжат работать.'
        }
        'none' {
            $IpSetHint.Text = 'Сейчас none: IPSet-правила не выбирают IP-адреса. Следующее нажатие включит any — под IPSet-правила попадут все IP-адреса, что может мешать открытию некоторых сайтов. После смены перезапустите стратегию.'
            $IpSetButton.ToolTip = 'Следующее нажатие выберет any: IPSet-правила будут применяться ко всем IP-адресам. Это может вызвать проблемы с доступом к отдельным ресурсам.'
        }
        'any' {
            $IpSetHint.Text = 'Сейчас any: под IPSet-правила попадают любые IP-адреса. Это может мешать открытию некоторых сайтов. Следующее нажатие восстановит загруженный список IP. После смены перезапустите стратегию.'
            $IpSetButton.ToolTip = 'Следующее нажатие вернёт loaded: IPSet-правила снова будут применяться только к адресам из сохранённого ipset-all.txt.'
        }
        default {
            $IpSetHint.Text = 'Состояние IPSet не распознано. Проверьте файл lists/ipset-all.txt.'
            $IpSetButton.ToolTip = 'Переключить режим IPSet Filter.'
        }
    }

    switch ([string]$YoutubeCombo.SelectedValue) {
        'ws-fake' {
            $YoutubeHint.Text = 'Эффект: для TCP/443 к googlevideo.com включится профиль с Fake-последовательностями и MultiDisorder для начального TLS-запроса. Может помочь при проблемах с загрузкой видео; результат зависит от сети. Нажмите «Сохранить» и перезапустите стратегию.'
        }
        'ws-disorder' {
            $YoutubeHint.Text = 'Эффект: для TCP/443 к googlevideo.com включится профиль MultiDisorder — альтернативный способ обработки фрагментов начального TLS-запроса. Может помочь при проблемах с загрузкой видео. Нажмите «Сохранить» и перезапустите стратегию.'
        }
        'ws-disorder2' {
            $YoutubeHint.Text = 'Эффект: для TCP/443 к googlevideo.com включится второй вариант MultiDisorder с другими точками обработки TLS-запроса. Это альтернативный профиль, который стоит проверить, если первый не помог. Нажмите «Сохранить» и перезапустите стратегию.'
        }
        default {
            $YoutubeHint.Text = 'Эффект: дополнительный профиль YouTube для googlevideo.com отключён. Остальные правила выбранной стратегии остаются активны. Нажмите «Сохранить» и перезапустите стратегию.'
        }
    }
}

function Update-SettingsControls {
    $game = Read-GameSettings
    Set-ComboSelection $GameModeCombo $game.Mode
    $IpSetValue.Text = Get-IpSetLabel (Get-IpSetMode)
    Set-ComboSelection $YoutubeCombo (Get-YoutubeMode)
    Update-SettingsHints
    $AutoUpdateButton.Content = if (Test-Path $UpdateFlag) { 'Фоновая проверка обновлений: включена' } else { 'Фоновая проверка обновлений: выключена' }
    $StartMinimizedButton.Content = if (Test-Path $script:StartMinimizedFlag) { 'Сворачивать в трей при запуске: включено' } else { 'Сворачивать в трей при запуске: выключено' }
    $StartupButton.Content = if (Test-StartupTask) { 'Автозапуск: включён' } else { 'Автозапуск: выключен' }
    $CheckNowButton.IsEnabled = -not $script:UpdateCheckInProgress
}

function Get-Strategies {
    $files = @(Get-ChildItem -LiteralPath $RootDir -Filter '*.bat' -File | Where-Object { $_.Name -notlike 'service*' })
    @($files | Sort-Object { [regex]::Replace($_.Name, '(\d+)', { param($m) $m.Value.PadLeft(8, '0') }) })
}

function Get-InstalledStrategy {
    try {
        $item = Get-ItemProperty -LiteralPath 'HKLM:\System\CurrentControlSet\Services\zapret' -Name 'zapret-discord-youtube' -ErrorAction Stop
        return [string]$item.'zapret-discord-youtube'
    } catch { return '' }
}

function Update-Status {
    $serviceState = 'Не установлена'
    $serviceRunning = $false
    try {
        $service = Get-Service -Name 'zapret' -ErrorAction Stop
        $serviceState = if ($service.Status -eq 'Running') { 'Работает' } else { 'Остановлена' }
        $serviceRunning = ($service.Status -eq 'Running')
    } catch {}

    $driverState = 'Не найден'
    try {
        $driver = Get-Service -Name 'WinDivert' -ErrorAction Stop
        $driverState = if ($driver.Status -eq 'Running') { 'Работает' } else { 'Остановлен' }
    } catch {}

    $processRunning = (@(Get-Process -Name 'winws2' -ErrorAction SilentlyContinue).Count -gt 0)
    $active = $serviceRunning -or $processRunning
    $ServiceValue.Text = $serviceState
    $ProcessValue.Text = if ($processRunning) { 'Запущен' } else { 'Не запущен' }
    $DriverValue.Text = $driverState

    $installed = Get-InstalledStrategy
    if ($installed) {
        $StrategyValue.Text = $installed
    } elseif ($processRunning) {
        $StrategyValue.Text = 'Ручной запуск'
    } else {
        $StrategyValue.Text = 'Не запущена'
    }

    if ($active) {
        $StatusHeadline.Text = 'Zapret активен'
        $StatusDescription.Text = if ($serviceRunning -and $processRunning) { 'Служба запущена, процесс winws2.exe обнаружен.' } elseif ($serviceRunning) { 'Служба запущена. Проверьте процесс и доступность ресурсов.' } else { 'Работает ручная стратегия winws2.exe.' }
        $StatusTagText.Text = 'АКТИВЕН'
        $HeaderStatusText.Text = 'Работает'
        $StatusTag.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#153B37')
        $HeaderStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#153B37')
        $HeaderDot.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#52D6B8')
    } else {
        $StatusHeadline.Text = 'Zapret не запущен'
        $StatusDescription.Text = 'Служба и процесс обхода сейчас не активны. Выберите стратегию или откройте меню службы.'
        $StatusTagText.Text = 'ОСТАНОВЛЕН'
        $HeaderStatusText.Text = 'Остановлен'
        $StatusTag.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3A2D2D')
        $HeaderStatus.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#3A2D2D')
        $HeaderDot.Fill = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#E3A46B')
    }
}



# App preferences and background services.
$script:TaskName = 'ZapretControlCenter'
$script:AppDataDir = Join-Path $env:LOCALAPPDATA 'ZapretControl'
$script:LastNotifiedVersionFile = Join-Path $script:AppDataDir 'last_notified_version.txt'
$script:StartMinimizedFlag = Join-Path $script:AppDataDir 'start_minimized.enabled'
$script:UpdateCheckInProgress = $false
$script:ExitRequested = $false
$script:TrayReleaseUrl = $null
$script:NotifyIcon = $null
$script:UpdateProcess = $null
$script:UpdateResultPath = $null
$script:UpdateManual = $false
$script:UpdatePollTimer = $null
$script:StatusTimer = $null
$script:UpdateTimer = $null
$script:StartupCheckTimer = $null

function Test-StartupTask {
    try {
        return ($null -ne (Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue))
    } catch { return $false }
}

function Set-StartupTask {
    if (Test-StartupTask) {
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false -ErrorAction Stop
        Write-Log 'Автозапуск приложения отключён.'
        return
    }

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $powershellExe = Join-Path $PSHOME 'powershell.exe'
    $taskArguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $PSCommandPath + '"'
    $action = New-ScheduledTaskAction -Execute $powershellExe -Argument $taskArguments -WorkingDirectory $RootDir
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name
    $principal = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Zapret Control Center — запуск в системном трее и фоновая проверка релизов.' -Force | Out-Null
    Write-Log 'Автозапуск приложения включён. При следующем входе Windows оно запустится в системном трее.'
}

function Show-MainWindow {
    if (-not $script:MainWindow.IsVisible) {
        $script:MainWindow.ShowInTaskbar = $true
        $script:MainWindow.Show()
    }
    $script:MainWindow.ShowInTaskbar = $true
    $script:MainWindow.WindowState = [System.Windows.WindowState]::Normal
    $script:MainWindow.Activate() | Out-Null
}

function Show-TrayNotice {
    param([string]$Title, [string]$Message, [string]$Url = $null)
    if (-not $script:NotifyIcon) { return }
    $script:TrayReleaseUrl = $Url
    $script:NotifyIcon.BalloonTipTitle = $Title
    $script:NotifyIcon.BalloonTipText = $Message
    $script:NotifyIcon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
    $script:NotifyIcon.ShowBalloonTip(10000)
}

function Start-BackgroundUpdateCheck {
    param([switch]$Manual)

    if ($script:UpdateCheckInProgress) { return }
    if (-not $Manual -and -not (Test-Path $UpdateFlag)) { return }

    $workerScript = Join-Path $PSScriptRoot 'CheckUpdates.ps1'
    if (-not (Test-Path -LiteralPath $workerScript)) {
        Write-Log 'Не найден ui\CheckUpdates.ps1. Обновите файлы приложения.'
        if ($Manual) { Show-TrayNotice 'Zapret Control' 'Не найден сценарий проверки обновлений.' }
        return
    }

    try {
        if (-not (Test-Path $script:AppDataDir)) {
            New-Item -ItemType Directory -Path $script:AppDataDir -Force | Out-Null
        }

        $script:UpdateResultPath = Join-Path $script:AppDataDir ('update-check-' + [Guid]::NewGuid().ToString('N') + '.json')
        $script:UpdateManual = [bool]$Manual
        $powerShellExe = Join-Path $PSHOME 'powershell.exe'
        $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
            $workerScript + '" -RootDir "' + $script:RootDir + '" -ResultPath "' + $script:UpdateResultPath + '"'
        if ($Manual) { $arguments += ' -Manual' }

        $script:UpdateProcess = Start-Process -FilePath $powerShellExe -ArgumentList $arguments -WorkingDirectory $script:RootDir -WindowStyle Hidden -PassThru -ErrorAction Stop
        $script:UpdateCheckInProgress = $true
        Update-SettingsControls
        if ($script:UpdatePollTimer) { $script:UpdatePollTimer.Start() }
        Write-Log 'Запущена проверка обновлений в отдельном процессе.'
    } catch {
        $script:UpdateCheckInProgress = $false
        Update-SettingsControls
        Write-Log "Не удалось запустить проверку обновлений: $($_.Exception.Message)"
        if ($Manual) { Show-TrayNotice 'Zapret Control' 'Не удалось запустить проверку обновлений.' }
    }
}

function Complete-BackgroundUpdateCheck {
    param([object]$Result)

    $script:UpdateCheckInProgress = $false
    Update-SettingsControls

    if (-not $Result -or -not $Result.Ok) {
        $errorMessage = if ($Result -and $Result.Error) { [string]$Result.Error } else { 'Фоновый процесс не вернул результат.' }
        Write-Log "Проверка обновлений не удалась: $errorMessage"
        if ($script:UpdateManual) {
            Show-TrayNotice 'Zapret Control' 'Не удалось проверить обновления. Проверьте подключение к интернету.'
        }
        return
    }

    if ($Result.IsNewer) {
        $lastNotified = ''
        if (Test-Path $script:LastNotifiedVersionFile) {
            $lastNotified = (Get-Content -LiteralPath $script:LastNotifiedVersionFile -Raw -ErrorAction SilentlyContinue).Trim()
        }

        if ($script:UpdateManual -or $lastNotified -ne $Result.RemoteVersion) {
            if (-not (Test-Path $script:AppDataDir)) {
                New-Item -ItemType Directory -Path $script:AppDataDir -Force | Out-Null
            }
            [IO.File]::WriteAllText($script:LastNotifiedVersionFile, [string]$Result.RemoteVersion, [Text.Encoding]::UTF8)
            Show-TrayNotice 'Доступно обновление Zapret' ("Установлена версия {0}, доступна {1}. Нажмите на уведомление, чтобы открыть релиз." -f $Result.LocalVersion, $Result.RemoteVersion) ([string]$Result.ReleaseUrl)
            Write-Log "Найдена новая версия $($Result.RemoteVersion)."
        } else {
            Write-Log "Новая версия $($Result.RemoteVersion) уже была показана ранее."
        }
    } elseif ($script:UpdateManual) {
        Show-TrayNotice 'Zapret Control' ("Установлена последняя версия {0}." -f $Result.LocalVersion)
        Write-Log 'Обновлений не найдено.'
    } else {
        Write-Log "Проверка обновлений завершена. Установлена версия $($Result.LocalVersion)."
    }
}

function Poll-BackgroundUpdateCheck {
    if (-not $script:UpdateProcess) { return }
    try {
        if (-not $script:UpdateProcess.HasExited) { return }
    } catch {
        return
    }

    if ($script:UpdatePollTimer) { $script:UpdatePollTimer.Stop() }
    $exitCode = $script:UpdateProcess.ExitCode
    $script:UpdateProcess.Dispose()
    $script:UpdateProcess = $null

    $result = $null
    try {
        if (Test-Path -LiteralPath $script:UpdateResultPath) {
            $json = [IO.File]::ReadAllText($script:UpdateResultPath)
            if (-not [string]::IsNullOrWhiteSpace($json)) {
                $result = $json | ConvertFrom-Json -ErrorAction Stop
            }
        }
    } catch {
        $result = [pscustomobject]@{ Ok = $false; Error = $_.Exception.Message }
    } finally {
        if ($script:UpdateResultPath) {
            Remove-Item -LiteralPath $script:UpdateResultPath -Force -ErrorAction SilentlyContinue
        }
        $script:UpdateResultPath = $null
    }

    if (-not $result) {
        $result = [pscustomobject]@{
            Ok = $false
            Error = "Процесс проверки завершился с кодом $exitCode без результата."
        }
    }
    Complete-BackgroundUpdateCheck $result
}

function Initialize-TrayIcon {
    if (-not ('ZapretTrayNative' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class ZapretTrayNative {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool DestroyIcon(IntPtr handle);
}
"@
    }

    $bitmap = [System.Drawing.Bitmap]::new(32, 32)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

    $background = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(21,59,66))
    $foreground = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(105,224,211))
    $font = [System.Drawing.Font]::new('Segoe UI', 19, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $format = [System.Drawing.StringFormat]::new()
    $format.Alignment = [System.Drawing.StringAlignment]::Center
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center
    $graphics.FillEllipse($background, 1, 1, 30, 30)
    $graphics.DrawString('Z', $font, $foreground, [System.Drawing.RectangleF]::new(0,0,32,32), $format)

    $iconHandle = $bitmap.GetHicon()
    $trayIconImage = [System.Drawing.Icon]::FromHandle($iconHandle).Clone()
    [void][ZapretTrayNative]::DestroyIcon($iconHandle)

    $format.Dispose()
    $font.Dispose()
    $background.Dispose()
    $foreground.Dispose()
    $graphics.Dispose()
    $bitmap.Dispose()

    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $menu.ShowItemToolTips = $true
    $showItem = $menu.Items.Add('Открыть Zapret Control')
    $showItem.ToolTipText = 'Показать главное окно Zapret Control.'
    $checkItem = $menu.Items.Add('Проверить обновления')
    $checkItem.ToolTipText = 'Сравнить установленную версию с последним релизом GitHub.'
    [void]$menu.Items.Add('-')
    $exitItem = $menu.Items.Add('Выход')
    $exitItem.ToolTipText = 'Полностью закрыть приложение и убрать значок из системного трея.'

    $showItem.Add_Click({ Show-MainWindow })
    $checkItem.Add_Click({ Start-BackgroundUpdateCheck -Manual })
    $exitItem.Add_Click({
        $script:ExitRequested = $true
        if ($script:StatusTimer) { $script:StatusTimer.Stop() }
        if ($script:UpdateTimer) { $script:UpdateTimer.Stop() }
        if ($script:UpdatePollTimer) { $script:UpdatePollTimer.Stop() }
        if ($script:UpdateProcess -and -not $script:UpdateProcess.HasExited) { try { $script:UpdateProcess.Kill() } catch { } }
        if ($script:NotifyIcon) {
            $script:NotifyIcon.Visible = $false
            $script:NotifyIcon.Dispose()
            $script:NotifyIcon = $null
        }
        $script:MainWindow.Close()
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvokeShutdown([System.Windows.Threading.DispatcherPriority]::Background)
    })

    $script:NotifyIcon = New-Object System.Windows.Forms.NotifyIcon
    $script:NotifyIcon.Icon = $trayIconImage
    $script:NotifyIcon.Text = 'Zapret Control — работает в фоне'
    $script:NotifyIcon.ContextMenuStrip = $menu
    $script:NotifyIcon.Visible = $true
    $script:NotifyIcon.Add_DoubleClick({ Show-MainWindow })
    $script:NotifyIcon.Add_BalloonTipClicked({
        if ($script:TrayReleaseUrl) {
            Start-Process -FilePath $script:TrayReleaseUrl | Out-Null
        } else {
            Show-MainWindow
        }
    })
    $script:TrayIconImage = $trayIconImage
    $script:TrayMenu = $menu
}

function Initialize-UpdatePolling {
    $script:UpdatePollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:UpdatePollTimer.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:UpdatePollTimer.Add_Tick({ Poll-BackgroundUpdateCheck })
}

function Open-ServiceMenu {
    param([string]$Hint = '')
    $servicePath = Join-Path $RootDir 'service.bat'
    $arguments = '/k ""' + $servicePath + '" admin"'
    Start-Process -FilePath $env:ComSpec -ArgumentList $arguments -WorkingDirectory $RootDir | Out-Null
    if ($Hint) { Write-Log $Hint } else { Write-Log 'Открыто штатное меню service.bat.' }
}

$strategies = Get-Strategies
foreach ($file in $strategies) { [void]$StrategyCombo.Items.Add($file.Name) }
$StrategyCombo.Add_SelectionChanged({
    $selectedStrategy = [string]$StrategyCombo.SelectedItem
    if (-not [string]::IsNullOrWhiteSpace($selectedStrategy)) {
        $StrategyHint.Text = "Будет запущен файл '$selectedStrategy' вручную с правами администратора. Выбор не устанавливает службу и не включает автозапуск."
    }
})
if ($StrategyCombo.Items.Count -gt 0) { $StrategyCombo.SelectedIndex = 0 }
else { $StrategyCombo.IsEnabled = $false; $LaunchButton.IsEnabled = $false }

$GameModeCombo.SelectedValuePath = 'Tag'
$YoutubeCombo.SelectedValuePath = 'Tag'
$GameModeCombo.Add_SelectionChanged({ Update-SettingsHints })
$YoutubeCombo.Add_SelectionChanged({ Update-SettingsHints })
Update-SettingsControls

$LaunchButton.Add_Click({
    try {
        $name = [string]$StrategyCombo.SelectedItem
        if ([string]::IsNullOrWhiteSpace($name)) { throw 'Выберите стратегию из списка.' }
        $path = Join-Path $RootDir $name
        if (-not (Test-Path -LiteralPath $path)) { throw 'Файл стратегии не найден.' }
        $cmdArgs = '/c ""' + $path + '""'
        Start-Process -FilePath $env:ComSpec -ArgumentList $cmdArgs -WorkingDirectory $RootDir -WindowStyle Minimized | Out-Null
        Write-Log "Запущена стратегия: $name"
        $StrategyHint.Text = 'Команда запуска отправлена. Обновите статус через несколько секунд.'
        Update-Status
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Не удалось запустить стратегию', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        Write-Log "Ошибка запуска: $($_.Exception.Message)"
    }
})

$StopButton.Add_Click({
    $answer = [System.Windows.MessageBox]::Show('Остановить службу zapret и все процессы winws/winws2? Подключения, использующие обход, могут прерваться.', 'Остановка Zapret', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
    if ($answer -ne 'Yes') { return }
    try {
        $service = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if ($service -and $service.Status -ne 'Stopped') { Stop-Service -Name 'zapret' -Force -ErrorAction Stop }
        Get-Process -Name 'winws','winws2' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Write-Log 'Запрошена остановка службы и процессов обхода.'
        Update-Status
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Ошибка остановки', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        Write-Log "Ошибка остановки: $($_.Exception.Message)"
    }
})

$SaveGameButton.Add_Click({
    try {
        Save-GameMode ([string]$GameModeCombo.SelectedValue)
        Write-Log "Game Filter сохранён: $([string]$GameModeCombo.SelectedValue)."
        Update-SettingsControls
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Ошибка настройки', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})

$IpSetButton.Add_Click({
    try { Switch-IpSetMode; Update-SettingsControls }
    catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'IPSet Filter', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
        Write-Log "IPSet: $($_.Exception.Message)"
    }
})

$SaveYoutubeButton.Add_Click({
    try {
        Save-YoutubeMode ([string]$YoutubeCombo.SelectedValue)
        Write-Log "YouTube WS сохранён: $([string]$YoutubeCombo.SelectedValue)."
        Update-SettingsControls
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Ошибка настройки', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})

$AutoUpdateButton.Add_Click({
    try {
        if (Test-Path $UpdateFlag) {
            Remove-Item -LiteralPath $UpdateFlag -Force
            Write-Log 'Автопроверка обновлений выключена.'
        } else {
            if (-not (Test-Path $UtilsDir)) { New-Item -ItemType Directory -Path $UtilsDir -Force | Out-Null }
            [IO.File]::WriteAllText($UpdateFlag, "ENABLED" + [Environment]::NewLine, [Text.Encoding]::ASCII)
            Write-Log 'Автопроверка обновлений включена.'
        }
        Update-SettingsControls
        if (Test-Path $UpdateFlag) { Start-BackgroundUpdateCheck }
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Ошибка настройки', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})

$StartMinimizedButton.Add_Click({
    try {
        if (Test-Path -LiteralPath $script:StartMinimizedFlag) {
            Remove-Item -LiteralPath $script:StartMinimizedFlag -Force
            Write-Log 'Запуск со сворачиванием в трей выключен. При следующем запуске окно будет показано.'
        } else {
            if (-not (Test-Path -LiteralPath $script:AppDataDir)) {
                New-Item -ItemType Directory -Path $script:AppDataDir -Force | Out-Null
            }
            [IO.File]::WriteAllText($script:StartMinimizedFlag, "ENABLED" + [Environment]::NewLine, [Text.Encoding]::ASCII)
            Write-Log 'Запуск со сворачиванием в трей включён. Окно будет скрыто при следующем запуске.'
        }
        Update-SettingsControls
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Настройка запуска', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        Write-Log "Не удалось изменить сворачивание при запуске: $($_.Exception.Message)"
    }
})

$CheckNowButton.Add_Click({ Start-BackgroundUpdateCheck -Manual })
$StartupButton.Add_Click({
    try {
        Set-StartupTask
        Update-SettingsControls
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message, 'Настройка автозапуска', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
        Write-Log "Не удалось изменить автозапуск: $($_.Exception.Message)"
    }
})

$ServiceButton.Add_Click({ Open-ServiceMenu })
$SidebarService.Add_Click({ Open-ServiceMenu })
$DiagnosticsButton.Add_Click({ Open-ServiceMenu 'Открыто меню service.bat. Для диагностики выберите пункт 12 (Run Diagnostics).' })
$TestsButton.Add_Click({
    $testFile = Join-Path $UtilsDir 'test zapret.ps1'
    if (-not (Test-Path -LiteralPath $testFile)) {
        [System.Windows.MessageBox]::Show('Не найден utils\test zapret.ps1.', 'Тесты', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
        return
    }
    $arguments = '-NoExit -NoProfile -ExecutionPolicy Bypass -File "' + $testFile + '"'
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WorkingDirectory $RootDir | Out-Null
    Write-Log 'Запущен штатный сценарий тестирования стратегий.'
})
$OpenFolderButton.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $RootDir + '"') | Out-Null })
$SidebarFolder.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $RootDir + '"') | Out-Null })
$RefreshButton.Add_Click({ Update-Status; Write-Log 'Статус обновлён вручную.' })
$ClearLogButton.Add_Click({ $LogList.Items.Clear() })
$NavHome.Add_Click({ $MainScroll.ScrollToVerticalOffset(0) })
$NavSettings.Add_Click({ $MainScroll.ScrollToVerticalOffset(420) })
$NavLogs.Add_Click({ $MainScroll.ScrollToVerticalOffset(1200) })

$script:MainWindow = $window
Initialize-TrayIcon
Initialize-UpdatePolling

$window.Add_Closing({
    param($sender, $eventArgs)
    if (-not $script:ExitRequested) {
        $eventArgs.Cancel = $true
        $sender.Hide()
        $sender.ShowInTaskbar = $false
        if (-not $script:TrayCloseHintShown) {
            $script:TrayCloseHintShown = $true
            Show-TrayNotice 'Zapret Control работает в фоне' 'Приложение свернуто в системный трей. Для открытия дважды нажмите значок Z.'
        }
    }
})

$window.Add_StateChanged({
    if ($script:MainWindow.WindowState -eq [System.Windows.WindowState]::Minimized) {
        $script:MainWindow.Hide()
        $script:MainWindow.ShowInTaskbar = $false
    }
})

$script:StatusTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:StatusTimer.Interval = [TimeSpan]::FromSeconds(4)
$script:StatusTimer.Add_Tick({ Update-Status })
$script:StatusTimer.Start()

$script:StartupCheckTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:StartupCheckTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:StartupCheckTimer.Add_Tick({
    $script:StartupCheckTimer.Stop()
    if (Test-Path $UpdateFlag) { Start-BackgroundUpdateCheck }
})
$script:StartupCheckTimer.Start()

$script:UpdateTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:UpdateTimer.Interval = [TimeSpan]::FromMinutes(30)
$script:UpdateTimer.Add_Tick({
    if (Test-Path $UpdateFlag) { Start-BackgroundUpdateCheck }
})
$script:UpdateTimer.Start()

Write-Log 'Интерфейс запущен с правами администратора.'
Write-Log "Найдены стратегии: $($strategies.Count)."
Write-Log 'Закрытие окна скрывает приложение в системный трей.'
if ($RootDir -match '[^\u0000-\u007F]') {
    Write-Log 'Внимание: путь установки содержит не-ASCII символы. В README рекомендуется путь без кириллицы.'
}
Update-Status

if ($Background -or (Test-Path -LiteralPath $script:StartMinimizedFlag)) {
    $window.Opacity = 0
    $window.Show()
    $window.Hide()
    $window.Opacity = 1
    $window.ShowInTaskbar = $false
} else {
    $window.Show()
}

[System.Windows.Threading.Dispatcher]::Run()

$script:StatusTimer.Stop()
$script:UpdateTimer.Stop()
$script:StartupCheckTimer.Stop()
if ($script:UpdatePollTimer) { $script:UpdatePollTimer.Stop() }
if ($script:UpdateProcess -and -not $script:UpdateProcess.HasExited) { try { $script:UpdateProcess.Kill() } catch { } }
if ($script:NotifyIcon) {
    $script:NotifyIcon.Visible = $false
    $script:NotifyIcon.Dispose()
}
if ($script:TrayIconImage) { $script:TrayIconImage.Dispose() }
if ($script:TrayMenu) { $script:TrayMenu.Dispose() }
