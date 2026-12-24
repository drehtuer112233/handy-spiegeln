# Handy spiegeln: kleine Windows-App um scrcpy (WLAN-Debugging)
param([int]$TestSeconds = 0, [switch]$TestQr, [string]$TestShot)   # Test-Parameter nur für Entwicklung

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$ScriptPath   = $MyInvocation.MyCommand.Path
$AppDir       = Split-Path -Parent $ScriptPath
$DataDir      = Join-Path $env:LOCALAPPDATA 'HandySpiegel'      # Einstellungen, Protokoll, heruntergeladene Werkzeuge
$ToolsDir     = Join-Path $DataDir 'tools'
New-Item -ItemType Directory -Force $ToolsDir | Out-Null
$SettingsFile = Join-Path $DataDir 'einstellungen.json'
$LogFile      = Join-Path $DataDir 'protokoll.txt'
$ShotDir      = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Handy-Screenshots'
$QrDll        = Join-Path $ToolsDir 'QRCoder.dll'

function Find-Tools {
    # scrcpy: eigener Download, sonst winget, sonst PATH
    $script:ScrcpyExe = @(
        Get-ChildItem (Join-Path $ToolsDir 'scrcpy*') -Recurse -Filter scrcpy.exe -ErrorAction SilentlyContinue
        Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Genymobile.scrcpy*" -Recurse -Filter scrcpy.exe -ErrorAction SilentlyContinue
    ) | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    if (-not $script:ScrcpyExe) {
        $c = Get-Command scrcpy.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { $script:ScrcpyExe = $c.Source }
    }
    # adb: Android SDK (falls vorhanden), sonst das adb, das bei scrcpy dabei ist
    $script:Adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    if (-not (Test-Path $script:Adb) -and $script:ScrcpyExe) { $script:Adb = Join-Path (Split-Path $script:ScrcpyExe) 'adb.exe' }
    $env:ADB = $script:Adb
}
Find-Tools

# ---------------------------------------------------------------- Einstellungen
$S = [ordered]@{ Quality = 'Mittel'; Orientation = '0'; ScreenOff = $false; StayAwake = $true
                 Audio = $true; OnTop = $false; AutoReconnect = $true; AutoStart = $true }
if (Test-Path $SettingsFile) {
    try {
        $json = Get-Content $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.psobject.Properties) { if ($S.Contains($p.Name)) { $S[$p.Name] = $p.Value } }
    } catch {}
}
function Save-Settings { try { $S | ConvertTo-Json | Set-Content $SettingsFile -Encoding UTF8 } catch {} }

$QualityArgs = @{
    Hoch    = @('--video-bit-rate=16M')
    Mittel  = @('--max-size=1600', '--video-bit-rate=8M')
    Sparsam = @('--max-size=1024', '--video-bit-rate=4M', '--max-fps=30')
}

# ---------------------------------------------------------------- Fehlertexte
$Problems = @{
    notfound = @{
        t = 'Handy nicht gefunden'
        x = 'Im WLAN meldet sich kein Handy mit eingeschaltetem WLAN-Debugging.'
        s = '1. Am Handy: Einstellungen › System › Entwickleroptionen › Debugging über WLAN einschalten.`n2. Handy und PC müssen im selben WLAN sein, nicht im Gast-WLAN und nicht im mobilen Netz.`n3. Nach einem Neustart oder WLAN-Wechsel schaltet Android das oft wieder aus.`n4. Danach auf „Starten“ klicken.'
    }
    notpaired = @{
        t = 'PC ist nicht gekoppelt'
        x = 'Das Handy ist zu sehen, lässt diesen PC aber nicht zu. Einmal neu koppeln, dann klappt es wieder dauerhaft.'
        s = ''
    }
    connectfail = @{
        t = 'Handy antwortet nicht'
        x = 'Das Handy war gerade noch zu sehen, nimmt die Verbindung aber nicht an. Meistens ist WLAN-Debugging inzwischen wieder aus.'
        s = '1. Am Handy prüfen, ob „Debugging über WLAN“ noch eingeschaltet ist. Android schaltet es oft von selbst ab.`n2. Dann auf „Neu starten“ klicken.`n3. Klappt es immer noch nicht: unten neu koppeln.'
    }
    unauthorized = @{
        t = 'Am Handy bestätigen'
        x = 'Das Handy fragt, ob dieser PC Debugging nutzen darf.'
        s = '1. Handy entsperren und den Dialog „Debugging zulassen?“ mit „Zulassen“ bestätigen.`n2. Am besten „Immer von diesem Computer zulassen“ anhaken.`n3. Danach auf „Starten“ klicken.'
    }
    disconnected = @{
        t = 'Verbindung verloren'
        x = 'Die Verbindung zum Handy ist abgerissen.'
        s = '1. Ist das Handy noch im selben WLAN? Ein WLAN-Wechsel schaltet WLAN-Debugging ab.`n2. Am Handy prüfen, ob „Debugging über WLAN“ noch an ist.`n3. Dann auf „Neu starten“ klicken.'
    }
    encoder = @{
        t = 'Video ließ sich nicht starten'
        x = 'Das Handy konnte das Bild in dieser Qualität nicht übertragen.'
        s = '1. Unter „Qualität“ auf „Sparsam“ stellen.`n2. Dann auf „Starten“ klicken.'
    }
    pairnotfound = @{
        t = 'Kopplungsdialog nicht gefunden'
        x = 'Am Handy ist kein Kopplungsfenster offen, oder es ist schon wieder zu.'
        s = '1. Am Handy: Debugging über WLAN › „Gerät über einen Kopplungscode koppeln“ antippen.`n2. Das Fenster mit dem Code offen lassen und den Code hier eingeben.'
    }
    pairfail = @{
        t = 'Kopplung fehlgeschlagen'
        x = 'Der Code wurde nicht angenommen. Er ist nur kurz gültig und ändert sich jedes Mal.'
        s = '1. Am Handy einen neuen Kopplungscode anzeigen lassen.`n2. Den Code sofort eingeben und auf „Koppeln“ klicken.'
    }
    notconnected = @{
        t = 'Noch nicht verbunden'
        x = 'Diese Funktion braucht eine Verbindung zum Handy.'
        s = 'Erst auf „Starten“ klicken.'
    }
    setupfail = @{
        t = 'Einrichtung fehlgeschlagen'
        x = 'Die benötigten Werkzeuge (scrcpy mit adb) ließen sich nicht herunterladen.'
        s = '1. Ist der PC mit dem Internet verbunden? Das ist nur beim allerersten Start nötig.`n2. Dann auf „Starten“ klicken, die App versucht es erneut.`n3. Alternativ in PowerShell: winget install --id Genymobile.scrcpy -e'
    }
    qrtimeout = @{
        t = 'QR-Code wurde nicht gescannt'
        x = 'Innerhalb von 2 Minuten hat sich kein Handy über den QR-Code gemeldet.'
        s = '1. Am Handy: Einstellungen › System › Entwickleroptionen › Debugging über WLAN › „Gerät über einen QR-Code koppeln“.`n2. Handy und PC müssen im selben WLAN sein.`n3. Dann hier erneut auf „Mit QR-Code koppeln“ klicken.'
    }
    scrcpyfail = @{
        t = 'Spiegelung ist abgebrochen'
        x = 'scrcpy hat mit einem Fehler aufgehört.'
        s = '1. Auf „Neu starten“ klicken.`n2. Hilft das nicht, die Qualität auf „Sparsam“ stellen.`n3. Genaueres steht unten im Protokoll.'
    }
    internal = @{
        t = 'Interner Fehler'
        x = 'In der App ist etwas schiefgegangen.'
        s = 'Auf „Neu starten“ klicken. Die Details stehen im Protokoll.'
    }
}

foreach ($p in $Problems.Values) { $p.s = $p.s.Replace('`n', [string][char]10) }

# ---------------------------------------------------------------- Hintergrundarbeiten (eigener Runspace)
$ConnectWork = {
    param($adb, $hard)
    $log = New-Object System.Collections.ArrayList
    function Add-Log($t) { [void]$log.Add($t) }
    function Out-Result($h) { $h.log = $log; return $h }
    function Get-Devices {
        foreach ($l in ((& $adb devices 2>&1 | Out-String) -split "`r?`n")) {
            if ($l -match '^(\S+)\s+(device|unauthorized|offline)\s*$') { [pscustomobject]@{ serial = $Matches[1]; state = $Matches[2] } }
        }
    }
    function Find-Service($type, $sec) {
        $end = (Get-Date).AddSeconds($sec)
        do {
            foreach ($line in (& $adb mdns services 2>&1)) {
                if ("$line" -match "$type\S*\s+(\d+\.\d+\.\d+\.\d+:\d+)") { return $Matches[1] }
            }
            Start-Sleep -Milliseconds 700
        } while ((Get-Date) -lt $end)
        return $null
    }
    function Out-Connected($t) {
        $m = (& $adb -s $t shell getprop ro.product.model 2>&1 | Out-String).Trim()
        if (-not $m -or $m -match 'error') { $m = 'Handy' }
        return Out-Result @{ ok = $true; target = $t; model = $m }
    }

    if ($hard) {
        Add-Log 'adb wird zurückgesetzt …'
        & $adb disconnect 2>&1 | Out-Null
        & $adb kill-server 2>&1 | Out-Null
    }
    & $adb start-server 2>&1 | Out-Null

    $devs = @(Get-Devices)
    $ready = $devs | Where-Object state -eq 'device' | Select-Object -First 1
    if ($ready) { Add-Log "Schon verbunden: $($ready.serial)"; return Out-Connected $ready.serial }
    if ($devs | Where-Object state -eq 'unauthorized') { return Out-Result @{ ok = $false; code = 'unauthorized' } }

    Add-Log 'Suche im WLAN (mDNS) …'
    $t = Find-Service '_adb-tls-connect' 12
    if (-not $t) {
        if (Find-Service '_adb-tls-pairing' 1) { return Out-Result @{ ok = $false; code = 'notpaired' } }
        return Out-Result @{ ok = $false; code = 'notfound' }
    }
    Add-Log "Gefunden: $t"
    $out = (& $adb connect $t 2>&1 | Out-String).Trim()
    Add-Log "adb connect: $out"
    for ($i = 0; $i -lt 8; $i++) {
        $d = Get-Devices | Where-Object serial -eq $t | Select-Object -First 1
        if ($d.state -eq 'device') { return Out-Connected $t }
        if ($d.state -eq 'unauthorized') { return Out-Result @{ ok = $false; code = 'unauthorized' } }
        Start-Sleep -Milliseconds 500
    }
    if ($out -match 'authenticate' -or (Find-Service '_adb-tls-pairing' 2)) { return Out-Result @{ ok = $false; code = 'notpaired'; detail = $out } }
    return Out-Result @{ ok = $false; code = 'connectfail'; detail = $out }
}

$PairWork = {
    param($adb, $code)
    $log = New-Object System.Collections.ArrayList
    $end = (Get-Date).AddSeconds(12); $p = $null
    do {
        foreach ($line in (& $adb mdns services 2>&1)) {
            if ("$line" -match '_adb-tls-pairing\S*\s+(\d+\.\d+\.\d+\.\d+:\d+)') { $p = $Matches[1] }
        }
        if (-not $p) { Start-Sleep -Milliseconds 700 }
    } while (-not $p -and (Get-Date) -lt $end)
    if (-not $p) { return @{ ok = $false; code = 'pairnotfound'; log = $log } }
    $out = (& $adb pair $p $code 2>&1 | Out-String).Trim()
    [void]$log.Add("adb pair: $out")
    if ($out -match 'Successfully paired') { return @{ ok = $true; log = $log } }
    return @{ ok = $false; code = 'pairfail'; detail = $out; log = $log }
}

$SetupWork = {
    # lädt beim ersten Start scrcpy (mit adb) von GitHub und QRCoder von NuGet
    param($toolsDir, $needScrcpy, $needQr)
    $log = New-Object System.Collections.ArrayList
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ua = @{ 'User-Agent' = 'HandySpiegel' }
    try {
        if ($needScrcpy) {
            $rel = Invoke-RestMethod 'https://api.github.com/repos/Genymobile/scrcpy/releases/latest' -Headers $ua -UseBasicParsing
            $asset = $rel.assets | Where-Object name -match '^scrcpy-win64-v[\d.]+\.zip$' | Select-Object -First 1
            if (-not $asset) { throw 'In der neuesten scrcpy-Version gibt es keinen Windows-Download.' }
            $zip = Join-Path $toolsDir $asset.name
            [void]$log.Add("Lade $($asset.name) …")
            Invoke-WebRequest $asset.browser_download_url -OutFile $zip -Headers $ua -UseBasicParsing
            if ($asset.digest -match '^sha256:([0-9a-f]{64})$') {
                $hash = (Get-FileHash $zip -Algorithm SHA256).Hash
                if ($hash -ne $Matches[1].ToUpper()) { Remove-Item $zip; throw 'Prüfsumme des scrcpy-Downloads stimmt nicht.' }
                [void]$log.Add('Prüfsumme in Ordnung')
            }
            Expand-Archive $zip $toolsDir -Force
            Remove-Item $zip
            [void]$log.Add("scrcpy $($rel.tag_name) eingerichtet")
        }
        if ($needQr) {
            $v = '1.10.0'
            $pkg = Join-Path $toolsDir 'qrcoder.zip'; $tmp = Join-Path $toolsDir 'qrcoder_tmp'
            [void]$log.Add("Lade QRCoder $v …")
            Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/qrcoder/$v/qrcoder.$v.nupkg" -OutFile $pkg -UseBasicParsing
            Expand-Archive $pkg $tmp -Force
            Copy-Item (Join-Path $tmp 'lib\net40\QRCoder.dll') (Join-Path $toolsDir 'QRCoder.dll') -Force
            Remove-Item $pkg; Remove-Item $tmp -Recurse -Force
            [void]$log.Add('QRCoder eingerichtet')
        }
        return @{ ok = $true; log = $log }
    } catch {
        return @{ ok = $false; code = 'setupfail'; detail = $_.Exception.Message; log = $log }
    }
}

$QrPairWork = {
    # wartet, bis das Handy den QR-Code gescannt hat und sich per mDNS meldet, dann koppeln
    param($adb, $name, $pass, $sync)
    $log = New-Object System.Collections.ArrayList
    & $adb start-server 2>&1 | Out-Null
    $end = (Get-Date).AddSeconds(120); $p = $null
    $pattern = '^' + [regex]::Escape($name) + '\s+_adb-tls-pairing\S*\s+(\d+\.\d+\.\d+\.\d+:\d+)'
    while (-not $p -and -not $sync.cancel -and (Get-Date) -lt $end) {
        foreach ($line in (& $adb mdns services 2>&1)) { if ("$line" -match $pattern) { $p = $Matches[1] } }
        if (-not $p) { Start-Sleep -Milliseconds 800 }
    }
    if ($sync.cancel) { return @{ ok = $false; code = 'cancel'; log = $log } }
    if (-not $p) { return @{ ok = $false; code = 'qrtimeout'; log = $log } }
    [void]$log.Add("Handy hat QR-Code gescannt: $p")
    $out = (& $adb pair $p $pass 2>&1 | Out-String).Trim()
    [void]$log.Add("adb pair: $out")
    if ($out -match 'Successfully paired') { return @{ ok = $true; log = $log } }
    return @{ ok = $false; code = 'pairfail'; detail = $out; log = $log }
}

$RotateWork = {
    param($adb, $t, $mode)
    $log = New-Object System.Collections.ArrayList
    if ($mode -eq 'auto') {
        $o = & $adb -s $t shell wm user-rotation free 2>&1 | Out-String
        & $adb -s $t shell settings put system accelerometer_rotation 1 2>&1 | Out-Null
    } else {
        & $adb -s $t shell settings put system accelerometer_rotation 0 2>&1 | Out-Null
        & $adb -s $t shell settings put system user_rotation $mode 2>&1 | Out-Null
        $o = & $adb -s $t shell wm user-rotation lock $mode 2>&1 | Out-String
    }
    if ($o.Trim()) { [void]$log.Add("wm: $($o.Trim())") }
    $state = (& $adb -s $t get-state 2>&1 | Out-String).Trim()
    if ($state -ne 'device') { return @{ ok = $false; code = 'disconnected'; log = $log } }
    return @{ ok = $true; mode = $mode; log = $log }
}

$ShotWork = {
    param($adb, $t, $file)
    $log = New-Object System.Collections.ArrayList
    & $adb -s $t shell screencap -p /sdcard/handyspiegel_tmp.png 2>&1 | Out-Null
    $o = & $adb -s $t pull /sdcard/handyspiegel_tmp.png "$file" 2>&1 | Out-String
    & $adb -s $t shell rm /sdcard/handyspiegel_tmp.png 2>&1 | Out-Null
    if (Test-Path $file) { return @{ ok = $true; file = $file; log = $log } }
    [void]$log.Add($o.Trim())
    return @{ ok = $false; code = 'disconnected'; log = $log }
}

# ---------------------------------------------------------------- Oberfläche
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Handy spiegeln" Width="520" SizeToContent="Height" MaxHeight="1000"
        ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        Background="#17181C" FontFamily="Segoe UI" FontSize="13" Foreground="#E8EAED">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F2F3F5"/>
      <Setter Property="Background" Value="#33363E"/>
      <Setter Property="Padding" Value="14,8"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8"
                    Padding="{TemplateBinding Padding}" BorderThickness="1" BorderBrush="{TemplateBinding BorderBrush}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.82"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.65"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Setter Property="BorderBrush" Value="Transparent"/>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#4F8EF7"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Seg" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="MinWidth" Value="76"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#22242A"/>
      <Setter Property="CornerRadius" Value="12"/>
      <Setter Property="Padding" Value="16"/>
      <Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="H" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#AEB3BC"/>
      <Setter Property="Margin" Value="0,0,0,10"/>
    </Style>
    <Style x:Key="Note" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#7D828C"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,10,0,0"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E8EAED"/>
      <Setter Property="Margin" Value="0,4"/>
      <Setter Property="Cursor" Value="Hand"/>
    </Style>
  </Window.Resources>

  <ScrollViewer VerticalScrollBarVisibility="Auto">
    <StackPanel Margin="20">
      <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
        <Image Name="AppIcon" Width="38" Height="38" Margin="0,0,12,0"/>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Handy spiegeln" FontSize="22" FontWeight="SemiBold"/>
          <TextBlock Text="Handybildschirm per WLAN-Debugging am PC" Foreground="#8A8F98"/>
        </StackPanel>
      </StackPanel>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <StackPanel Orientation="Horizontal">
            <Ellipse Name="StatusDot" Width="12" Height="12" Fill="#8A8F98" Margin="0,0,10,0" VerticalAlignment="Center"/>
            <TextBlock Name="StatusTitle" Text="Bereit" FontSize="16" FontWeight="SemiBold"/>
          </StackPanel>
          <TextBlock Name="StatusText" TextWrapping="Wrap" Foreground="#C4C8CF" Margin="22,6,0,0"/>
          <Border Name="StepsBox" Visibility="Collapsed" Background="#2B2E35" CornerRadius="8" Padding="12" Margin="22,10,0,0">
            <TextBlock Name="StepsText" TextWrapping="Wrap" LineHeight="21"/>
          </Border>
          <StackPanel Name="PairPanel" Visibility="Collapsed" Margin="22,10,0,0">
            <Button Name="BtnQr" Content="Mit QR-Code koppeln" Style="{StaticResource Primary}" HorizontalAlignment="Left"/>
            <StackPanel Name="QrBox" Visibility="Collapsed" Margin="0,10,0,0">
              <Border Background="White" CornerRadius="8" Padding="12" HorizontalAlignment="Left">
                <Image Name="QrImage" Width="210" Height="210" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
              </Border>
              <TextBlock TextWrapping="Wrap" Foreground="#C4C8CF" LineHeight="20" Margin="0,8,0,0"
                         Text="Am Handy: Einstellungen › System › Entwickleroptionen › Debugging über WLAN › „Gerät über einen QR-Code koppeln“ und diesen Code scannen."/>
              <Button Name="BtnQrCancel" Content="Abbrechen" HorizontalAlignment="Left" Margin="0,8,0,0"/>
            </StackPanel>
            <TextBlock Text="Oder mit Kopplungscode:" Foreground="#AEB3BC" FontWeight="SemiBold" Margin="0,14,0,4"/>
            <TextBlock TextWrapping="Wrap" Foreground="#C4C8CF" LineHeight="20"
                       Text="Am Handy: Debugging über WLAN › „Gerät über einen Kopplungscode koppeln“. Den 6-stelligen Code hier eingeben und das Fenster am Handy offen lassen."/>
            <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
              <TextBox Name="PairCode" Width="130" FontSize="18" Padding="8,4" MaxLength="6" VerticalContentAlignment="Center"
                       Background="#2B2E35" Foreground="#E8EAED" BorderBrush="#4A4E58" CaretBrush="#E8EAED"/>
              <Button Name="BtnPair" Content="Koppeln" Style="{StaticResource Primary}" Margin="8,0,0,0"/>
            </StackPanel>
          </StackPanel>
          <WrapPanel Margin="0,14,0,0">
            <Button Name="BtnStart" Content="▶  Starten" Style="{StaticResource Primary}"/>
            <Button Name="BtnRestart" Content="↻  Neu starten"/>
            <Button Name="BtnStop" Content="■  Stoppen"/>
            <Button Name="BtnPairShow" Content="Neu koppeln …" Background="Transparent" BorderBrush="#3A3D45"/>
          </WrapPanel>
        </StackPanel>
      </Border>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <TextBlock Text="Bild am PC drehen" Style="{StaticResource H}"/>
          <StackPanel Orientation="Horizontal">
            <Button Name="O0"   Tag="0"   Content="0°"   Style="{StaticResource Seg}"/>
            <Button Name="O90"  Tag="90"  Content="90° ↻" Style="{StaticResource Seg}"/>
            <Button Name="O180" Tag="180" Content="180°" Style="{StaticResource Seg}"/>
            <Button Name="O270" Tag="270" Content="90° ↺" Style="{StaticResource Seg}"/>
          </StackPanel>
          <TextBlock Style="{StaticResource Note}" Text="Dreht nur das Fenster am PC, das Handy bleibt, wie es ist."/>
        </StackPanel>
      </Border>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <TextBlock Text="Handy drehen" Style="{StaticResource H}"/>
          <StackPanel Orientation="Horizontal">
            <Button Name="RotPortrait"  Tag="0"    Content="Hochformat"  Style="{StaticResource Seg}"/>
            <Button Name="RotLandscape" Tag="1"    Content="Querformat"  Style="{StaticResource Seg}"/>
            <Button Name="RotAuto"      Tag="auto" Content="Automatisch" Style="{StaticResource Seg}"/>
          </StackPanel>
          <TextBlock Style="{StaticResource Note}" Text="Stellt das Handy wirklich auf Hoch- oder Querformat. Apps mit festem Format bleiben so, wie sie sind."/>
        </StackPanel>
      </Border>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <TextBlock Text="Qualität" Style="{StaticResource H}"/>
          <StackPanel Orientation="Horizontal">
            <Button Name="QHoch"    Tag="Hoch"    Content="Hoch"    Style="{StaticResource Seg}"/>
            <Button Name="QMittel"  Tag="Mittel"  Content="Mittel"  Style="{StaticResource Seg}"/>
            <Button Name="QSparsam" Tag="Sparsam" Content="Sparsam" Style="{StaticResource Seg}"/>
          </StackPanel>
          <TextBlock Style="{StaticResource Note}" Text="Ruckelt das Bild oder hängt es hinterher, „Sparsam“ wählen."/>
        </StackPanel>
      </Border>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <TextBlock Text="Optionen" Style="{StaticResource H}"/>
          <CheckBox Name="ChkScreenOff" Content="Handybildschirm während der Spiegelung ausschalten"/>
          <CheckBox Name="ChkAwake"     Content="Handy wach halten, solange gespiegelt wird"/>
          <CheckBox Name="ChkAudio"     Content="Ton vom Handy am PC wiedergeben"/>
          <CheckBox Name="ChkTop"       Content="Spiegelfenster immer im Vordergrund"/>
          <CheckBox Name="ChkReconnect" Content="Bei Verbindungsabbruch automatisch neu verbinden"/>
          <CheckBox Name="ChkAutoStart" Content="Beim Öffnen der App sofort verbinden"/>
          <WrapPanel Margin="0,12,0,0">
            <Button Name="BtnShot"   Content="Screenshot speichern"/>
            <Button Name="BtnFolder" Content="Screenshot-Ordner" Background="Transparent" BorderBrush="#3A3D45"/>
            <Button Name="BtnShortcut" Content="Desktop-Verknüpfung" Background="Transparent" BorderBrush="#3A3D45"/>
          </WrapPanel>
        </StackPanel>
      </Border>

      <Border Style="{StaticResource Card}">
        <StackPanel>
          <TextBlock Text="Tasten im Spiegelfenster (linke Alt-Taste)" Style="{StaticResource H}"/>
          <TextBlock Foreground="#C4C8CF" LineHeight="21" TextWrapping="Wrap">
            Alt + F   Vollbild an/aus<LineBreak/>
            Alt + R   Handy drehen<LineBreak/>
            Alt + ← / →   Bild drehen<LineBreak/>
            Alt + O   Handybildschirm aus (Alt + Umschalt + O wieder an)<LineBreak/>
            Alt + H / B   Home / Zurück<LineBreak/>
            Alt + ↑ / ↓   Lauter / Leiser
          </TextBlock>
        </StackPanel>
      </Border>

      <Expander Header="Protokoll" Foreground="#AEB3BC">
        <TextBox Name="Log" Height="150" Margin="0,8,0,0" IsReadOnly="True" TextWrapping="Wrap"
                 VerticalScrollBarVisibility="Auto" FontFamily="Consolas" FontSize="11"
                 Background="#111214" Foreground="#AEB3BC" BorderBrush="#2B2E35"/>
      </Expander>
    </StackPanel>
  </ScrollViewer>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in $xaml.SelectNodes('//*[@Name]')) { $ui[$n.Name] = $win.FindName($n.Name) }
$brushes = New-Object Windows.Media.BrushConverter
function Get-Brush($c) { $brushes.ConvertFromString($c) }

function Set-AppIcon {
    if (-not $ScrcpyExe) { return }
    $png = Join-Path (Split-Path $ScrcpyExe) 'scrcpy.png'
    if (Test-Path $png) {
        $img = New-Object Windows.Media.Imaging.BitmapImage (New-Object Uri $png)
        $ui.AppIcon.Source = $img; $win.Icon = $img
    }
}
Set-AppIcon

# ---------------------------------------------------------------- Zustand
$script:Jobs       = New-Object System.Collections.ArrayList
$script:Proc       = $null
$script:Readers    = @()
$script:ProcLog    = New-Object System.Collections.ArrayList
$script:Target     = $null
$script:Model      = 'Handy'
$script:Stopping   = $false
$script:Showing    = $false
$script:Retries    = 0
$script:RetryTimer = $null
$script:QrActive   = $false
$script:QrSync     = $null
$script:AfterSetup = $null

Set-Content $LogFile '' -Encoding UTF8

function Write-Log($text) {
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $text
    $ui.Log.AppendText($line + "`r`n"); $ui.Log.ScrollToEnd()
    try { Add-Content $LogFile $line -Encoding UTF8 } catch {}
}

function Set-Status($kind, $title, $text, $steps) {
    $col = @{ idle = '#8A8F98'; busy = '#F5B942'; ok = '#3DD68C'; error = '#F26D6D' }[$kind]
    $ui.StatusDot.Fill = Get-Brush $col
    $ui.StatusTitle.Text = $title
    $ui.StatusText.Text = $text
    if ($steps) { $ui.StepsText.Text = $steps; $ui.StepsBox.Visibility = 'Visible' } else { $ui.StepsBox.Visibility = 'Collapsed' }
    if ($kind -ne 'error' -and -not $script:QrActive) { $ui.PairPanel.Visibility = 'Collapsed' }
    Update-Buttons
}

function Show-Problem($code, $detail) {
    $p = $Problems[$code]; if (-not $p) { $p = $Problems['internal'] }
    Set-Status 'error' $p.t $p.x $p.s
    if ($code -in 'notpaired', 'connectfail', 'pairfail', 'pairnotfound', 'qrtimeout') {
        $ui.PairPanel.Visibility = 'Visible'
    }
    Write-Log "Problem: $($p.t)"
    if ($detail) { Write-Log "  $detail" }
}

function Test-Running { $null -ne $script:Proc -and -not $script:Proc.HasExited }

function Update-Buttons {
    $busy = $script:Jobs.Count -gt 0
    $run  = Test-Running
    $ui.BtnStart.IsEnabled    = -not $busy -and -not $run
    $ui.BtnStop.IsEnabled     = $run
    $ui.BtnRestart.IsEnabled  = -not $busy
    $ui.BtnPair.IsEnabled     = -not $busy
    $ui.BtnPairShow.IsEnabled = -not $busy
    $ui.BtnQr.IsEnabled       = -not $busy
    foreach ($b in 'RotPortrait', 'RotLandscape', 'RotAuto', 'BtnShot') { $ui[$b].IsEnabled = -not $busy -and $null -ne $script:Target }
}

function Set-Selected($names, $value) {
    foreach ($n in $names) {
        if ("$($ui[$n].Tag)" -eq "$value") { $ui[$n].Background = Get-Brush '#4F8EF7' } else { $ui[$n].Background = Get-Brush '#33363E' }
    }
}

function Start-Background([scriptblock]$Work, [object[]]$ArgList, [scriptblock]$OnDone) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($Work.ToString())
    foreach ($a in $ArgList) { [void]$ps.AddArgument($a) }
    $h = $ps.BeginInvoke()
    [void]$script:Jobs.Add(@{ ps = $ps; h = $h; done = $OnDone })
    Update-Buttons
}

function Complete-Jobs {
    foreach ($j in @($script:Jobs)) {
        if (-not $j.h.IsCompleted) { continue }
        [void]$script:Jobs.Remove($j)
        $r = $null
        try {
            $out = @($j.ps.EndInvoke($j.h))
            if ($out.Count) { $r = $out[-1].psobject.BaseObject }
            foreach ($e in $j.ps.Streams.Error) { Write-Log "Fehler: $e" }
        } catch { Write-Log "Fehler: $($_.Exception.Message)" }
        $j.ps.Dispose()
        if (-not ($r -is [hashtable])) { $r = @{ ok = $false; code = 'internal' } }
        foreach ($l in $r.log) { Write-Log $l }
        Update-Buttons
        & $j.done $r
    }
}

# ---------------------------------------------------------------- Ablauf
function Install-Tools([bool]$withQr, [scriptblock]$then) {
    # gibt $true zurück, wenn alles da ist; sonst wird heruntergeladen und danach $then ausgeführt
    $needScrcpy = -not $ScrcpyExe -or -not (Test-Path $Adb)
    $needQr = $withQr -and -not (Test-Path $QrDll)
    if (-not $needScrcpy -and -not $needQr) { return $true }
    $what = @(); if ($needScrcpy) { $what += 'scrcpy mit adb (etwa 10 MB)' }; if ($needQr) { $what += 'der QR-Code-Baustein' }
    Set-Status 'busy' 'Einrichtung …' ('Einmalig wird ' + ($what -join ' und ') + ' heruntergeladen. Danach geht es sofort los.')
    $script:AfterSetup = $then
    Start-Background $SetupWork @($ToolsDir, $needScrcpy, $needQr) {
        param($r)
        if ($r.ok) {
            Find-Tools; Set-AppIcon
            Write-Log "adb: $Adb"; Write-Log "scrcpy: $ScrcpyExe"
            if ($script:AfterSetup) { & $script:AfterSetup }
        } else { Show-Problem $r.code $r.detail }
    }
    return $false
}

function New-RandomText([int]$len) {
    $chars = 'abcdefghijkmnpqrstuvwxyz23456789'
    $bytes = New-Object byte[] $len
    (New-Object Security.Cryptography.RNGCryptoServiceProvider).GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Start-QrPairing {
    if (-not (Install-Tools $true { Start-QrPairing })) { return }
    try {
        if (-not ('QRCoder.QRCodeGenerator' -as [type])) { [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($QrDll)) }
        $name = 'handyspiegel-' + (New-RandomText 6)
        $pass = New-RandomText 12
        $data = (New-Object QRCoder.QRCodeGenerator).CreateQrCode("WIFI:T:ADB;S:$name;P:$pass;;", [QRCoder.QRCodeGenerator+ECCLevel]::M)
        $bytes = (New-Object QRCoder.PngByteQRCode $data).GetGraphic(10)
        $bmp = New-Object Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.StreamSource = New-Object IO.MemoryStream (, $bytes); $bmp.EndInit()
        $ui.QrImage.Source = $bmp
    } catch { Show-Problem 'internal' $_.Exception.Message; return }

    Stop-Mirror
    $script:QrActive = $true
    $script:QrSync = [hashtable]::Synchronized(@{ cancel = $false })
    $ui.PairPanel.Visibility = 'Visible'; $ui.QrBox.Visibility = 'Visible'
    Set-Status 'busy' 'Warte auf das Handy …' 'Scanne den QR-Code mit dem Handy. Die App wartet bis zu 2 Minuten.'
    Write-Log "QR-Kopplung gestartet ($name)"
    Start-Background $QrPairWork @($Adb, $name, $pass, $script:QrSync) {
        param($r)
        $script:QrActive = $false; $ui.QrBox.Visibility = 'Collapsed'
        if ($r.ok) { Write-Log 'Kopplung erfolgreich'; Start-Connect $false }
        elseif ($r.code -eq 'cancel') { Set-Status 'idle' 'Koppeln abgebrochen' 'Zum Spiegeln auf „Starten“ klicken.' }
        else { Show-Problem $r.code $r.detail }
    }
}

function New-DesktopShortcut {
    $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Handy spiegeln.lnk'
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    $l.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $l.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
    $l.WorkingDirectory = $AppDir
    if ($ScrcpyExe) { $l.IconLocation = "$ScrcpyExe,0" }
    $l.Description = 'Handybildschirm per WLAN-Debugging am PC anzeigen'
    $l.Save()
    Write-Log "Verknüpfung angelegt: $lnk"
    [System.Windows.MessageBox]::Show('Auf dem Desktop liegt jetzt „Handy spiegeln“.', 'Handy spiegeln') | Out-Null
}

function Start-Connect([bool]$hard) {
    if (-not (Install-Tools $false { Start-Connect $false })) { return }
    if ($script:RetryTimer) { $script:RetryTimer.Stop(); $script:RetryTimer = $null
$script:QrActive   = $false
$script:QrSync     = $null
$script:AfterSetup = $null }
    $script:Target = $null
    if ($hard) { Set-Status 'busy' 'Neustart …' 'Die Verbindung wird zurückgesetzt und das Handy neu gesucht.' }
    else       { Set-Status 'busy' 'Suche Handy …' 'Das dauert meistens nur ein paar Sekunden.' }
    Start-Background $ConnectWork @($Adb, $hard) {
        param($r)
        if ($r.ok) {
            $script:Target = $r.target; $script:Model = $r.model
            Write-Log "Verbunden mit $($r.model) ($($r.target))"
            Start-Mirror
        } else { Show-Problem $r.code $r.detail }
    }
}

function Start-Mirror {
    if (-not $script:Target) { return }
    $a = @('-s', $script:Target, "--window-title=$($script:Model)", "--display-orientation=$($S.Orientation)") + $QualityArgs[$S.Quality]
    if ($S.ScreenOff)  { $a += '--turn-screen-off' }
    if ($S.StayAwake)  { $a += '--stay-awake' }
    if (-not $S.Audio) { $a += '--no-audio' }
    if ($S.OnTop)      { $a += '--always-on-top' }

    $psi = New-Object Diagnostics.ProcessStartInfo $ScrcpyExe
    $psi.Arguments = ($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['ADB'] = $Adb
    $psi.WorkingDirectory = Split-Path $ScrcpyExe

    Write-Log "scrcpy $($psi.Arguments)"
    $script:ProcLog.Clear()
    $script:Stopping = $false
    $script:Showing = $false
    $script:ProcStart = Get-Date
    try { $script:Proc = [Diagnostics.Process]::Start($psi) }
    catch { Show-Problem 'scrcpyfail' $_.Exception.Message; return }
    $script:Readers = @(
        @{ r = $script:Proc.StandardOutput; t = $script:Proc.StandardOutput.ReadLineAsync() },
        @{ r = $script:Proc.StandardError;  t = $script:Proc.StandardError.ReadLineAsync() }
    )
    Set-Status 'busy' 'Spiegelung startet …' "Verbunden mit $($script:Model). Das Fenster öffnet sich gleich."
}

function Stop-Mirror {
    if (Test-Running) {
        $script:Stopping = $true
        try { $script:Proc.Kill(); [void]$script:Proc.WaitForExit(3000) } catch {}
    }
    $script:Proc = $null; $script:Readers = @()
}

function Restart-Mirror {
    # nach Änderung einer Einstellung: nur scrcpy neu starten
    if (Test-Running) { Write-Log 'Einstellung geändert, Spiegelung wird neu gestartet'; Stop-Mirror; Start-Mirror }
}

function Set-Showing {
    $script:Showing = $true; $script:Retries = 0
    Set-Status 'ok' 'Spiegelung läuft' ('Verbunden mit ' + $script:Model + ' (' + $script:Target + '). Schließe das Spiegelfenster oder klicke auf „Stoppen“, um aufzuhören.')
}

function Read-Output {
    if ((Test-Running) -and -not $script:Showing -and ((Get-Date) - $script:ProcStart).TotalSeconds -gt 6) { Set-Showing }
    foreach ($rd in $script:Readers) {
        while ($rd.t -and $rd.t.IsCompleted) {
            $line = $null
            try { $line = $rd.t.Result } catch {}
            if ($null -eq $line) { $rd.t = $null; break }
            if ($line.Trim()) {
                [void]$script:ProcLog.Add($line); Write-Log $line
                if (-not $script:Showing -and $line -match '^INFO: (Texture|Renderer)') {
                    Set-Showing
                }
            }
            $rd.t = $rd.r.ReadLineAsync()
        }
    }
}

function Test-Exit {
    if ($null -eq $script:Proc -or -not $script:Proc.HasExited) { return }
    if (@($script:Readers | Where-Object { $_.t }).Count) { return }   # Ausgabe noch nicht fertig gelesen
    $code = $script:Proc.ExitCode
    $script:Proc = $null; $script:Readers = @()
    Write-Log "scrcpy beendet (Code $code)"
    $all = $script:ProcLog -join "`n"

    if ($script:Stopping) { Set-Status 'idle' 'Gestoppt' 'Zum erneuten Spiegeln auf „Starten“ klicken.'; return }
    if ($code -eq 0)      { Set-Status 'idle' 'Spiegelfenster geschlossen' 'Zum erneuten Spiegeln auf „Starten“ klicken.'; return }

    $p = 'scrcpyfail'
    if ($code -eq 2 -or $all -match 'disconnected|Device disconnected') { $p = 'disconnected' }
    elseif ($all -match 'unauthorized') { $p = 'unauthorized' }
    elseif ($all -match 'not found|offline|Could not find') { $p = 'disconnected' }
    elseif ($all -match '(?i)encoder|MediaCodec|Could not open video') { $p = 'encoder' }

    if ($p -eq 'disconnected' -and $S.AutoReconnect -and $script:Retries -lt 3) {
        $script:Retries++
        Set-Status 'busy' 'Verbindung verloren' "Neuer Versuch $($script:Retries) von 3 in ein paar Sekunden …"
        $script:RetryTimer = New-Object Windows.Threading.DispatcherTimer
        $script:RetryTimer.Interval = [TimeSpan]::FromSeconds(3)
        $script:RetryTimer.Add_Tick({ $script:RetryTimer.Stop(); $script:RetryTimer = $null
$script:QrActive   = $false
$script:QrSync     = $null
$script:AfterSetup = $null; Start-Connect $false })
        $script:RetryTimer.Start()
        return
    }
    $last = $script:ProcLog | Where-Object { $_ -match 'ERROR' } | Select-Object -Last 1
    Show-Problem $p $last
}

# ---------------------------------------------------------------- Ereignisse
$ui.BtnStart.Add_Click({ $script:Retries = 0; Start-Connect $false })
$ui.BtnRestart.Add_Click({ $script:Retries = 0; Stop-Mirror; Start-Connect $true })
$ui.BtnStop.Add_Click({
    if ($script:RetryTimer) { $script:RetryTimer.Stop(); $script:RetryTimer = $null
$script:QrActive   = $false
$script:QrSync     = $null
$script:AfterSetup = $null }
    Stop-Mirror; Set-Status 'idle' 'Gestoppt' 'Zum erneuten Spiegeln auf „Starten“ klicken.'
})
$ui.BtnPairShow.Add_Click({
    Set-Status 'error' 'Neu koppeln' 'Nötig, wenn dieser PC am Handy nicht mehr zugelassen ist.' ''
    $ui.StatusDot.Fill = Get-Brush '#F5B942'
    $ui.PairPanel.Visibility = 'Visible'; $ui.PairCode.Focus() | Out-Null
})
$doPair = {
    $code = $ui.PairCode.Text.Trim()
    if ($code -notmatch '^\d{6}$') { Set-Status 'error' 'Code prüfen' 'Der Kopplungscode hat genau 6 Ziffern.' ''; $ui.PairPanel.Visibility = 'Visible'; return }
    Stop-Mirror
    Set-Status 'busy' 'Kopple …' 'Das Kopplungsfenster am Handy bitte offen lassen.'
    Start-Background $PairWork @($Adb, $code) {
        param($r)
        if ($r.ok) { $ui.PairCode.Text = ''; Write-Log 'Kopplung erfolgreich'; Start-Connect $false }
        else { Show-Problem $r.code $r.detail }
    }
}
$ui.BtnPair.Add_Click($doPair)
$ui.BtnQr.Add_Click({ Start-QrPairing })
$ui.BtnQrCancel.Add_Click({ if ($script:QrSync) { $script:QrSync.cancel = $true }; Write-Log 'QR-Kopplung abgebrochen' })
$ui.BtnShortcut.Add_Click({ try { New-DesktopShortcut } catch { Show-Problem 'internal' $_.Exception.Message } })
$ui.PairCode.Add_KeyDown({ if ($_.Key -eq 'Return') { & $doPair } })

$orientButtons = 'O0', 'O90', 'O180', 'O270'
foreach ($n in $orientButtons) {
    $ui[$n].Add_Click({ param($sender) $S.Orientation = "$($sender.Tag)"; Save-Settings; Set-Selected $orientButtons $S.Orientation; Restart-Mirror })
}
$qualButtons = 'QHoch', 'QMittel', 'QSparsam'
foreach ($n in $qualButtons) {
    $ui[$n].Add_Click({ param($sender) $S.Quality = "$($sender.Tag)"; Save-Settings; Set-Selected $qualButtons $S.Quality; Restart-Mirror })
}
foreach ($n in 'RotPortrait', 'RotLandscape', 'RotAuto') {
    $ui[$n].Add_Click({
        param($sender)
        if (-not $script:Target) { Show-Problem 'notconnected'; return }
        $mode = "$($sender.Tag)"
        Start-Background $RotateWork @($Adb, $script:Target, $mode) {
            param($r)
            if ($r.ok) {
                $label = @{ '0' = 'Hochformat'; '1' = 'Querformat'; 'auto' = 'automatische Drehung' }[$r.mode]
                Write-Log "Handy auf $label gestellt"
                Set-Selected @('RotPortrait', 'RotLandscape', 'RotAuto') $r.mode
            } else { Show-Problem $r.code }
        }
    })
}
$ui.BtnShot.Add_Click({
    if (-not $script:Target) { Show-Problem 'notconnected'; return }
    New-Item -ItemType Directory -Force $ShotDir | Out-Null
    $file = Join-Path $ShotDir ('Handy_{0:yyyy-MM-dd_HH-mm-ss}.png' -f (Get-Date))
    Start-Background $ShotWork @($Adb, $script:Target, $file) {
        param($r)
        if ($r.ok) { Write-Log "Screenshot gespeichert: $($r.file)"; Start-Process explorer.exe "/select,`"$($r.file)`"" }
        else { Show-Problem $r.code }
    }
})
$ui.BtnFolder.Add_Click({ New-Item -ItemType Directory -Force $ShotDir | Out-Null; Start-Process explorer.exe "`"$ShotDir`"" })

$checks = @{ ChkScreenOff = 'ScreenOff'; ChkAwake = 'StayAwake'; ChkAudio = 'Audio'; ChkTop = 'OnTop'; ChkReconnect = 'AutoReconnect'; ChkAutoStart = 'AutoStart' }
foreach ($k in $checks.Keys) {
    $ui[$k].IsChecked = [bool]$S[$checks[$k]]
    $handler = {
        param($sender)
        $key = $checks[$sender.Name]
        $S[$key] = [bool]$sender.IsChecked; Save-Settings
        if ($key -in 'ScreenOff', 'StayAwake', 'Audio', 'OnTop') { Restart-Mirror }
    }
    $ui[$k].Add_Checked($handler); $ui[$k].Add_Unchecked($handler)
}

Set-Selected $orientButtons $S.Orientation
Set-Selected $qualButtons $S.Quality

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(150)
$timer.Add_Tick({
    try { Complete-Jobs; Read-Output; Test-Exit; Update-Buttons }
    catch { Write-Log "Fehler: $($_.Exception.Message)" }
})

$win.Add_ContentRendered({
    $timer.Start()
    Write-Log "adb: $Adb"; Write-Log "scrcpy: $ScrcpyExe"
    if ($TestQr) { Start-QrPairing }
    elseif ($S.AutoStart -or $TestSeconds) { Start-Connect $false }
    else { Set-Status 'idle' 'Bereit' 'Auf „Starten“ klicken, um das Handy zu spiegeln.' }
    if ($TestSeconds) {
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromSeconds($TestSeconds)
        $t.Add_Tick({
            Write-Log "TEST-ENDE Status: $($ui.StatusTitle.Text)"
            if ($TestShot) {
                $el = $win.Content
                $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$el.ActualWidth), ([int]$el.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
                $rtb.Render($el)
                $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
                $fs = [IO.File]::Create($TestShot); $enc.Save($fs); $fs.Close()
            }
            if ($script:QrSync) { $script:QrSync.cancel = $true }
            $win.Close()
        })
        $t.Start()
    }
})
$win.Add_Closing({ $timer.Stop(); Stop-Mirror; Save-Settings })

Set-Status 'idle' 'Bereit' ''
try { [void]$win.ShowDialog() }
catch {
    try { Add-Content $LogFile "ABSTURZ: $_" -Encoding UTF8 } catch {}
    [System.Windows.MessageBox]::Show("Die App ist abgestürzt:`n$($_.Exception.Message)`n`nDetails: $LogFile", 'Handy spiegeln') | Out-Null
}