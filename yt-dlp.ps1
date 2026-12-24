[CmdletBinding()]
param( 
   [Parameter(Mandatory)][string]$url,
   [ValidateSet(
      'get-infojson',
      'list',
      'instant',
      'noprompt',
      'quick',
      'max',
      'min',
      'check',
      'thumbnails',
      'storyboards'
   )]
   [string]$mode = 'quick',
   [string]$destination, 
   [Switch]$SkipPrompt,
   $InfoJson,
   [String]$GivenName,
   [String]$Browser,
   [String]$BrowserProfile,
   [Switch]$ImpersonateGeneric,
   [String]$Referer,
   [Switch]$skipAlreadyExistsPrompt,
   [Switch]$AutoRetryInfoJson
)

Clear-Host
Set-Location $PSScriptRoot
. ..\#lib\functions.ps1
. ..\#lib\functions-forms.ps1
. .\yt-dlp_functions.ps1
. .\yt-dlp_guis.ps1
. .\yt-dlp-debug.ps1
. .\gui-others.ps1
Show-PassedArgumentTable

foreach ($name in 'destination', 'InfoJson', 'GivenName', 'Browser', 'BrowserProfile', 'Referer') {
   if ($PSBoundParameters.ContainsKey($name) -and "$($PSBoundParameters[$name])" -eq '0') {
      [void]$PSBoundParameters.Remove($name)
      Set-Variable -Name $name -Value $null
   }
}

# chcp 65001 > $null
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Capture how the script itself was originally invoked
$script:MainScriptPath = $PSCommandPath
$script:OriginalBoundParameters = $PSBoundParameters
$script:OriginalArgs = $args

$Debug = $false
if ($PSBoundParameters.ContainsKey('Debug')) {
   $DebugPreference = 'Inquire'
   $Debug = $true
}

if ( $Verbose) {
   $VerbosePreference = 'Continue'
}


if (-not($url -or $mode)) {
   Write-Host "Url : $url"
   Write-Host "Mode: $mode"
   Write-Host 'Both download mode and url are required' -ForegroundColor Red
   return     
}

$ytdlPath = 'C:\mega\program-files\yt-dlp\yt-dlp.exe'
$EsPath = 'C:\mega\program-files\Everything\es.exe'
$EverythingHttpServerUrl = 'http://localhost:7777'
$UidPrefix = 'GfmsUid'

$BaseParameters = @( $url, '--progress')
$CurrentProxySettings = Get-Proxy
if ( $currentProxySettings.ProxyEnable -eq '1' ) { $BaseParameters += '--proxy', $currentProxySettings.ProxyServer } 

# Get FFmpeg location and add to base parameters
$ffmpegPath = . 'C:\mega\IDEs\powershell\ffmpeg\ffmpeg-find.ps1' -Variety yt-dlp
if ($ffmpegPath) {
   Write-Verbose "Using FFmpeg from: $ffmpegPath"
   $BaseParameters += '--ffmpeg-location', $ffmpegPath
   # $BaseParameters += '--downloader-args', ""
}
else {
   Write-Host $ffmpegPath
   Write-Warning 'FFmpeg not found.'
}

$host.ui.RawUI.WindowTitle = "yt-dlp.ps1 ""$url"""
Get-DiskFreeSpace
$UniqueId = Get-UniqueId

$CustomRanges = @()
$CustomRanges

$mode = $mode.ToLower()
switch ($mode) {

   'get-infojson' {
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJson = Get-InfoJson $ytdlPath $SecondaryBaseParameters
      $Selected = $InfoJson | ConvertFrom-Json -Depth 100 | Select-Object -Property id, display_id, title, fulltitle, channel, uploader_id, uploader, channel_id, description
      $Selected | Out-String -Width 200 | Write-Host

      Add-Type -AssemblyName System.Windows.Forms
      $result = [System.Windows.Forms.MessageBox]::Show(
         'Open full .info.json in Code?', 
         'Confirmation', 
         [System.Windows.Forms.MessageBoxButtons]::YesNo, 
         [System.Windows.Forms.MessageBoxIcon]::Question
      )

      if ($result -eq [System.Windows.Forms.DialogResult]::Yes) {
         $InfoJson | code -
      }
      exit
   }
    
   'list' {
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJson = Get-InfoJson $ytdlPath $SecondaryBaseParameters
      $InfoJSON | & $ytdlPath $InfoJSONParameters --print formats_table --load-info-json - ;
      $AfterListGui = GuiFromXaml($AfterListXaml)
      $AfterListGui.add_Loaded({
            Activate
            $AfterListGui.Activate()
            $AfterListGui.Focus()
         })
      $wpf_btnExit.add_click({
            $AfterListGui.close()
            exitAndCloseTerminal
         })
      $wpf_btnDownload.add_click({
            $AfterListGui.close()
            . $PSCommandPath -url $url -mode 'max' -infoJson $InfoJson
         })
      $AfterListGui.ShowDialog()
      exit
   }

   'thumbnails' {
      $InfoJson = Get-InfoJson -YtdlPath $ytdlPath
      $BaseParameters += '--skip-download', '--write-thumbnail', '--convert-thumbnails', 'jpg'
   }

   'storyboards' {
      $BaseParameters += @(
         '--keep-fragments',
         '--exec',
         'powershell -NoProfile -ExecutionPolicy Bypass -File C:\mega\IDEs\powershell\yt-dlp\yt-dlp-sb-post.ps1',
         '-f',
         'sb0/sb1/sb2/sb3'
      )
   }

   'instant' {
      $DefaultPath = 'x:\#downloads'
      if (Test-Path $DefaultPath) {
         $destination = $DefaultPath
      }
      else {
         $AlternativePath = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path
         $destination = $AlternativePath
      }
      & $ytdlPath $url -P $destination --yes-playlist --download-archive (Get-DownloadArchivePath)
      exit
   }

   'noprompt' {

      if (-not $destination) {
         Write-Host 'No destination provided. Please provide a destination path using the -destination parameter.' -ForegroundColor Red
         Pause
         exit
      }
    
      if ( -not (Test-Path $destination)) {
         Write-Error "Invalid path: $destination"
         Read-Host -Prompt 'Press Enter to continue...'
         Pause
         $newParams = $PSBoundParameters
         $newParams['mode'] = 'quick'  
         & $PSCommandPath @newParams
         exit $LASTEXITCODE
      }
    
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJson = Get-InfoJson -YtdlPath $ytdlPath -SecondaryBaseParameters $SecondaryBaseParameters -NoPrompt
      if ([string]::IsNullOrWhiteSpace($InfoJson)) {
         Write-Host 'Failed to retrieve info-json.' -ForegroundColor Red
         exit 1
      }

   }

   'quick' {
      Show-MainWindow -ytdlPath $ytdlPath
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJson = Get-InfoJson $ytdlPath $SecondaryBaseParameters
   }

   'max' {
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJSON = Get-InfoJson $ytdlPath $SecondaryBaseParameters
      Show-MainWindow -ytdlPath $ytdlPath $InfoJson
   }

   'min' {
      $destination = 'W:\#previews'
      $DownloadParameters = $BaseParameters
      $DownloadParameters += '-P', 'W:\#previews', '-S', '+size,+br,+res,+fps'
   }

   'check' {
      $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
      $InfoJson = Get-InfoJson $ytdlPath $SecondaryBaseParameters
      $InfoJSONFormatted = $InfoJSON | ConvertFrom-Json
      $extractor = $InfoJSONFormatted.extractor
      $videoId = $InfoJSONFormatted.id
      Write-Host $VideoId
      Pause
      exit
   }
    
   default {}
}

if ([string]::IsNullOrWhiteSpace($InfoJson)) {
   Write-Error 'Could not retrieve valid yt-dlp metadata; stopping before building download parameters.'
   exit 1
}

$DownloadParameters = Get-DownloadParameters $InfoJSON $UniqueId $BaseParameters
$InfoJSONFormatted = ConvertFrom-InfoJson $InfoJSON
$IsCollection = Test-InfoJsonCollection $InfoJSONFormatted
$Extractor = $InfoJSONFormatted.extractor
$VideoId = $InfoJSONFormatted.id
$UploaderId = $InfoJSONFormatted.uploader_id

Write-Host $url -ForegroundColor DarkCyan
$pathToJson = if (-not $IsCollection -and $VideoId) {
   Test-DownloadedInfoJson $Extractor $VideoId
}
if (-not $IsCollection -and (Test-DownloadSuccess $videoId)) {
   activate
   Write-Host "An entry for this video id already exists: $VideoId" -ForegroundColor DarkYellow
   & $EsPath $videoId
   if ($skipAlreadyExistsPrompt) {
      $response = 'Yes'
   }
   else {
      $response = guiAlreadyExistsPrompt
   }
   switch ( $response ) {
      Yes { Remove-Item $pathToJson }
      Cancel { exitAndCloseTerminal }
      No { exitAndCloseTerminal }
      Abort { Start-Process "ES:$videoId"; exitAndCloseTerminal }
      Continue { infoJsonOperations -pathToJson $pathToJson; exitAndCloseTerminal }
   }
}

$Options = generateParameters

# Prefer GUI/manual destination when available; keep CLI destination as fallback.
$effectiveDestination = $destination
if ($Options -and -not [string]::IsNullOrWhiteSpace($Options.Destination)) {
   $effectiveDestination = $Options.Destination
}

Show-DownloadInfo 

Write-Host
Write-Host
# if ($Debug) { Pause }
& $ytdlPath --update-to nightly   # perform an update before the execution
<#
  Ensure runtime parameters from CLI (Browser, Profile, Destination, Impersonate)
  are included in final download command. Previously only info-json retrieval
  used these, causing authenticated downloads to miss cookies.
#>

# Recompute or reuse secondary parameters (cookies, impersonation)
if (-not $SecondaryBaseParameters) {
   $SecondaryBaseParameters = Get-SecondaryBaseParameters -Browser $Browser -BrowserProfile $BrowserProfile -ImpersonateGeneric $ImpersonateGeneric -Referer $Referer
}
if ($SecondaryBaseParameters) {
   $DownloadParameters = $DownloadParameters + $SecondaryBaseParameters
}

# Ensure final destination uses GUI/manual selection when present.
if ($effectiveDestination) {
   $pIndex = [Array]::IndexOf($DownloadParameters, '-P')
   if ($pIndex -ge 0 -and ($pIndex + 1) -lt $DownloadParameters.Count) {
      $DownloadParameters[$pIndex + 1] = $effectiveDestination
   }
   else {
      $DownloadParameters += '-P', $effectiveDestination
   }
}

#  MARK: x🔥 
$FilesBeforeDownload = @()
if ($IsCollection -and $effectiveDestination -and (Test-Path -LiteralPath $effectiveDestination -PathType Container)) {
   $FilesBeforeDownload = @(
      Get-ChildItem -LiteralPath $effectiveDestination -File -Recurse -ErrorAction SilentlyContinue |
         Select-Object -ExpandProperty FullName
   )
}
& $YtdlPath $DownloadParameters   

if ($Extractor -eq 'generic') { $VideoId = '' }

$VideoId_forArchiving = if ($VideoId) { $VideoId } else { $UniqueId }
$UploaderId_forArchiving = if ($UploaderId) { $UploaderId } else { 'collection' }
$InfoJsonPath = "archive\$UploaderId_forArchiving- ($extractor)$VideoId_forArchiving-$($UidPrefix)_$UniqueId.info.json"
$InfoJSONFormatted |
   Remove-JsonKeys -KeyNamesToRemove 'formats', 'requested_formats', 'automatic_captions', 'automatic_captions_table' |
      ConvertTo-Json -Depth 100 |
         Out-File -FilePath $InfoJsonPath -Encoding utf8

#* After download
Start-Sleep -Seconds 2
# Write-Host 'video id: ' $videoId
# Write-Host 'video id type: ' $videoId.GetType().FullName
# Write-Host "is array: " ($videoId -is [array])
# write-Host "is IEnumerable: " ($videoId -is [System.Collections.IEnumerable])
# Write-Host "length: " $videoId.Length
if ($videoId -is [object[]]) {
   $videoId = $videoId[0]
}
if (-not $IsCollection -and (-not $videoId -or $videoId -eq 'master')) {
   $videoId = $UniqueId
}
if ($IsCollection) {
   $OutputFiles = @(
      if ($effectiveDestination -and (Test-Path -LiteralPath $effectiveDestination -PathType Container)) {
         Get-ChildItem -LiteralPath $effectiveDestination -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notin $FilesBeforeDownload } |
               Select-Object -ExpandProperty FullName
      }
   )
}
else {
   $OutputFiles = Test-DownloadSuccess $videoId
}
$DownloadSucceeded = $OutputFiles.Count -gt 0 -or ($IsCollection -and $LASTEXITCODE -eq 0)
if ($DownloadSucceeded) {
   Write-Ascii 'Success!'
   if ($Debug) {
      exit
   }
   if ($mode -eq 'noprompt') {
      Countdown -TotalSeconds 15
      exitAndCloseTerminal
   }
   $Destination = $effectiveDestination
   Show-DownloadCompleteWindow $InfoJsonPath $OutputFiles $Destination
}
else {
   $DownloadTarget = if ($IsCollection) { 'collection' } else { $videoId }
   Write-Host "Download failed for $DownloadTarget" -ForegroundColor Red
   restart -prompt -message "Download failed for $DownloadTarget. Do you want to retry?"
}