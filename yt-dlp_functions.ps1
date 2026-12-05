function restart {
  param(
    [string] $message,
    [Switch] $Prompt
  )
  
  if (-not $message) {
    $message = 'An error occurred. Do you want to retry?'
  }
  $MsgboxResult = 'Yes'
  if ($Prompt) {
    $MsgboxResult = [System.Windows.MessageBox]::Show("$stderr`n`n$message", 'Yt-ldp Error', 4, 32)
  }

  if ($MsgboxResult -eq 'Yes') {
    $scriptPath = $script:MainScriptPath
    $argList = @('-NoExit', '-File', "`"$scriptPath`"")

    foreach ($key in $script:OriginalBoundParameters.Keys) {
      $value = $script:OriginalBoundParameters[$key]

      if ($value -is [switch] -or $value -is [bool]) {
        if ($value) { $argList += "-$key" }
      }
      else {
        $argList += "-$key"
        $argList += "`"$value`""
      }
    }

    foreach ($arg in $script:OriginalArgs) {
      $argList += "`"$arg`""
    }

    Start-Process -FilePath 'pwsh' -ArgumentList $argList -WorkingDirectory (Get-Location).Path -NoNewWindow
    # & pwsh -File $scriptPath @paramsToPass @script:OriginalArgs
  }
  else {
    return $null
  }
}

function Test-DownloadSuccess {
  <#
  .SYNOPSIS
  Finds the completed download files for a video ID.

  .DESCRIPTION
  Searches the whole system with Everything's command-line client (es.exe,
  referenced by the script-scoped $EsPath variable) for files whose names
  contain the given video ID. Folders, metadata files (.json) and unfinished or
  temporary download files (.part, .ytdl, .tmp, .temp, .part-FragN) are
  excluded. If more than 100 raw matches are found, a warning is shown and the
  script pauses so the ID can be checked.

  .PARAMETER VideoId
  The video ID to search for. Empty, whitespace-only, $null, and 'master'
  values are rejected and return an empty array.

  .OUTPUTS
  [string[]] Full paths of the valid downloaded files. An empty array when none
  are found, so the result is also falsy in an `if` condition.

  .EXAMPLE
  $Files = Test-DownloadSuccess -VideoId 'dQw4w9WgXcQ'
  if ($Files.Count -gt 0) {
    Write-Host "Downloaded: $($Files -join ', ')"
  }

  .EXAMPLE
  Test-DownloadSuccess -VideoId 'dQw4w9WgXcQ' -Verbose
  Runs the check and prints every candidate path and its file/folder status.

  .NOTES
  Requires $EsPath to point to es.exe (Everything must be running).
  #>
  [CmdletBinding()]
  [OutputType([string[]])]
  param(
    [string]$VideoId
  )

  # Reject empty/whitespace/$null IDs and the bogus 'master' ID.
  # The leading comma stops PowerShell from unrolling the empty array into $null.
  if ([string]::IsNullOrWhiteSpace($VideoId) -or $VideoId -eq 'master') {
    return , @()
  }

  if (-not $EsPath -or -not (Test-Path -LiteralPath $EsPath -PathType Leaf)) {
    throw "es.exe not found. Set `$EsPath to the full path of es.exe."
  }

  $IgnoredExtensions = @('frag', 'mhtml', 'json', 'part', 'ytdl', 'tmp', 'temp')
  $ExclusionSegment = $IgnoredExtensions -join ';'
  $SearchTermWrapped = $videoId -replace '^-+', '"$0"'
  $esArgs = @($SearchTermWrapped, "!ext:$ExclusionSegment")

  Write-Host $esArgs
  Write-Host ___
  $Candidates = @(
    & $EsPath $esArgs |
      ForEach-Object { $_.Trim() } |
        Where-Object { $_ -ne '' }
  )

  if ($Candidates.Count -gt 100) {
    Write-Warning "More than 100 files found for video ID $VideoId."
    Pause
  }

  $ValidFiles = @(
    $Candidates | Where-Object {
      $IsFile = Test-Path -LiteralPath $_ -PathType Leaf
      Write-Verbose "Testing: $_ (is file: $IsFile)"
      $IsFile
    }
  )

  # The leading comma keeps the array intact when it has 0 or 1 items.
  return , $ValidFiles
}

function Test-DownloadedInfoJson {
  param( $extractor, $VideoId)

  $CurrentPath = 'archive'
  $LegacyPath = 'c:\mega\IDEs\powershell\yt-dlp archive'
  $SearchPattern = "*($extractor)$VideoId*.info.json"
    
  # Search in current path
  $currentPathResult = Get-ChildItem -Path $CurrentPath -Filter $SearchPattern -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($currentPathResult) {
    return $currentPathResult.FullName
  }
    
  # Search in legacy path
  $legacyPathResult = Get-ChildItem -Path $LegacyPath -Filter $SearchPattern -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($legacyPathResult) {
    return $legacyPathResult.FullName
  }
    
  return $false
}

function Get-SecondaryBaseParameters {
  param(
    [String]$Browser,
    [String]$BrowserProfile,
    [string]$ImpersonateGeneric = $false,
    [String]$Referer
  )

  $OutputParameters = @()
  
  # If browser parameters are provided via command line, use them directly
  if ($Browser -and $BrowserProfile) { 
    $OutputParameters += '--cookies-from-browser', "${Browser}:${BrowserProfile}"
  }
  # Otherwise, try to get from GUI if it exists
  elseif (Get-Command GenerateParameters -ErrorAction SilentlyContinue) {
    try {
      $Options = GenerateParameters
      if ($Options.IsCookies) { 
        $OutputParameters += '--cookies-from-browser', "$($Options.Browser):$($Options.BrowserProfile)"
      }
      if (-not $Referer -and $Options.Referer) {
        $Referer = $Options.Referer
      }
      if ($Options.ImpersonateGeneric) { 
        $ImpersonateGeneric = $true 
      }
    }
    catch {
      # GUI controls don't exist, skip
    }
  }
  
  if ($ImpersonateGeneric -eq $true) { 
    $OutputParameters += '--extractor-args', 'generic:impersonate' 
  }
  if ($Referer) {
    $OutputParameters += '--referer', $Referer
  }
  
  return $OutputParameters
}
function Get-DownloadParameters {
  param( $InfoJson, $UniqueId, $BaseParameters )

  $Options = GenerateParameters
  $destination = $Options.destination
  $DownloadParameters = $BaseParameters
  $DownloadParameters += '-P', $destination

  # Let yt-dlp resume collections per entry instead of treating the whole
  # URL as one item. The archive is shared by all wrapper invocations.
  if ($Options.DownloadCollection) {
    $DownloadParameters += '--yes-playlist' #, '--download-archive', (Get-DownloadArchivePath)
    if ($Options.PlaylistItems) {
      $DownloadParameters += '--playlist-items', $Options.PlaylistItems
    }
  }
  else {
    $DownloadParameters += '--no-playlist'
  }
    
  if ($Options.IsCookies) { 
    $DownloadParameters += '--cookies-from-browser', "$($Options.Browser):$($Options.BrowserProfile)"
  }
  if ($Options.CustomRange) {
    foreach ( $currentItem in $Options.Items ) {
      $DownloadParameters += '--download-sections', "*$currentItem"
      $CustomRanges += $currentItem
    } 
  }
  if ($Options.Referer) {
    $DownloadParameters += '--referer', $Options.Referer
  }
  if ($Options.CustomName) {
    $OutTemplate = "$($Options.CustomName) - $( $Options.customRange ? '_%(section_start)s' : '' ) $($UidPrefix)_$UniqueId  @[o].%(ext)s"
  }
  else {
    $OutTemplate = Get-OutputTemplate $InfoJson $UniqueId
  }
  if ($Options.FileNameSuffix) {
    $OutTemplate = $OutTemplate.Replace('.%(ext)s', "$($Options.FileNameSuffix).%(ext)s")
  }
  if ($Options.ImpersonateGeneric) { $DownloadParameters += '--extractor-args', 'generic:impersonate' }

  $DownloadParameters += '-o', $OutTemplate
  $DownloadParameters += '--embed-info-json', '--embed-subs', '--embed-metadata', '--embed-chapters'
  # $DownloadParameters += '--write-auto-subs'
        
  if ($Options.BestAudioOnly) { $DownloadParameters += '-f', 'bestaudio' }
  elseif ($Options.CustomFormat -and $Options.SelectedFormatId) {
    $DownloadParameters += '-f', $Options.SelectedFormatId
  }
  else {
    if ($Options.SevenTwenty) { $DownloadParameters += '-f', 'bestvideo[height<=720]+bestaudio/best[height<=720]' }
    if ($Options.TenEighty) { $DownloadParameters += '-f', 'bestvideo[height<=1080]+bestaudio/best[height<=1080]' }
  }

  return $DownloadParameters

}

function ConvertFrom-InfoJson {
  param(
    [Parameter(Mandatory)]
    [AllowEmptyString()]
    [string]$InfoJson
  )

  if ([string]::IsNullOrWhiteSpace($InfoJson)) {
    return $null
  }

  try {
    return $InfoJson | ConvertFrom-Json -Depth 100
  }
  catch {
    throw "The yt-dlp metadata is not valid JSON: $($_.Exception.Message)"
  }
}

function Test-InfoJsonCollection {
  param($InfoJsonObject)

  if (-not $InfoJsonObject) {
    return $false
  }
  return [bool]($InfoJsonObject._type -in @('playlist', 'multi_video') -or $InfoJsonObject.entries)
}

function Get-DownloadArchivePath {
  $ArchiveDirectory = Join-Path $PSScriptRoot 'archive'
  if (-not (Test-Path -LiteralPath $ArchiveDirectory -PathType Container)) {
    [void](New-Item -Path $ArchiveDirectory -ItemType Directory -Force)
  }
  return (Join-Path $ArchiveDirectory 'download-archive.txt')
}

function Show-DownloadInfo {
  $borderColor = 'DarkCyan'
  $headerColor = 'Cyan'
  $textColor = 'Yellow'
    
  # Draw top border
  Write-Host ('─' * ($Host.UI.RawUI.WindowSize.Width)) -ForegroundColor $borderColor
    
  # Show ASCII art with padding
  Write-Ascii $Extractor
  Write-Host
    
  # Create info block with consistent formatting
  $infoBlock = @(
    @{ Label = 'MODE'; Value = $mode }
    @{ Label = 'URL'; Value = $url }
    @{ Label = 'OUTPUT DIR'; Value = $Options.Destination }
  )
    
  # Display info block with proper alignment
  $labelWidth = ($infoBlock | ForEach-Object { $_.Label.Length } | Measure-Object -Maximum).Maximum + 2
  foreach ($item in $infoBlock) {
    $label = $item.Label.PadRight($labelWidth)
    Write-Host ' ┃ ' -ForegroundColor $borderColor -NoNewline
    Write-Host $label -ForegroundColor $headerColor -NoNewline
    Write-Host ' │ ' -ForegroundColor $borderColor -NoNewline
    Write-Host $item.Value -ForegroundColor $textColor
  }
    
  # Display output files
  Write-Host ' ┃ ' -ForegroundColor $borderColor -NoNewline
  Write-Host 'FILES'.PadRight($labelWidth) -ForegroundColor $headerColor -NoNewline
  Write-Host ' │ ' -ForegroundColor $borderColor
  foreach ($fileName in $OutputFiles) {
    Write-Host ' ┃ ' -ForegroundColor $borderColor -NoNewline
    Write-Host ''.PadRight($labelWidth) -NoNewline
    Write-Host ' │ ' -ForegroundColor $borderColor -NoNewline
    Write-Host $fileName -ForegroundColor $textColor
  }
    
  # Draw separator
  Write-Host ('─' * ($Host.UI.RawUI.WindowSize.Width)) -ForegroundColor $borderColor
    
  # Display command parameters in a vertical, color-coded list
  Write-Host ' COMMAND ' -BackgroundColor DarkGreen -ForegroundColor White
    
  foreach ($i in 0..($DownloadParameters.Count - 1)) {
    $bgColor = if ($i % 2 -eq 0) { 'DarkBlue' } else { 'DarkMagenta' }
    Write-Host (' {0,2}. ' -f ($i + 1)) -ForegroundColor White -BackgroundColor Gray -NoNewline
    Write-Host " $($DownloadParameters[$i]) " -ForegroundColor White -BackgroundColor $bgColor
  }
    
  # Draw bottom border
  Write-Host ('─' * ($Host.UI.RawUI.WindowSize.Width)) -ForegroundColor $borderColor
}

function Get-OutputFileNames {
  param( $OptionsObj, $InfoJSON, $OutTemplate, $BaseParameters )

  if ( $OptionsObj.CustomName ) {
    $OutTemplate = "$($OptionsObj.CustomName) - $( $OptionsObj.customRange ? '_%(section_start)s' : '' ) @[o].%(ext)s"
  }
  if ($OptionsObj.FileNameSuffix) {
    $OutTemplate = $OutTemplate.Replace('.%(ext)s', "$($OptionsObj.FileNameSuffix).%(ext)s")
  }
    
  $OutputFiles = @()
  
  $outFileName = $InfoJSON | & $ytdlPath '--load-info-json' - -O $OutTemplate $BaseParameters

  if ($OptionsObj.CustomRange) {
    foreach ($Item in $OptionsObj.Items) {
      $Timestamp = ConvertTo-Seconds $Item
      # Apply the replacements to the filename and add to the output list
      $modifiedFileName = $outFileName -replace ':', '：' -replace '_NA', "_$Timestamp.0"
      $OutputFiles += $modifiedFileName
    }
  }
  else {
    $OutputFiles += $outFileName
  }

  return $OutputFiles
}

function Get-OutputTemplate {
  param( $InfoJson, $UniqueId )

  $ExtractorHashTable = @{
    facebook  = '';
    hotstar   = '%(series)s- S%(season_number)sE%(episode_number)s- %(upload_date)s';
    zee5      = '%(series)s- S%(season_number)sE%(episode_number)s- %(upload_date)s';
    instagram = 'channel_%(channel)s';
    tiktok    = '';
    twitter   = 'channelId_%(channel_id)s did_%(display_id)s';
    vimeo     = '';
    youtube   = '';
    XHamster  = '';
    pornhub   = '%(cast)s';
  }

  $InfoJSONFormatted = $InfoJSON | ConvertFrom-Json
  $Extractor = $InfoJSONFormatted.extractor

  if (-not $Extractor) {
    throw 'Extractor not found in InfoJSON.'
  }
    
  # Build the template conditionally based on extractor
  $ExtractorSpecificSegment = $ExtractorHashTable[$Extractor]
  if (-not $ExtractorSpecificSegment -and $Extractor -match ':') {
    # $ExtractorSpecificSegment = $ExtractorHashTable[($Extractor -split ':')[0]]
    Write-Warning "Check this line in source code. `n Extractor = '$Extractor'"
  }
  $CustomRangeSegment = if ($Options.customRange) { '_%(section_start)s' } else { '' }
  $OutTemplate = "uploaderId_%(uploader_id)s $ExtractorSpecificSegment - uploader_﹝%(uploader)s﹞ (%(extractor)s)%(id)s $CustomRangeSegment $($UidPrefix)_$UniqueId [o].%(ext)s"

  return $OutTemplate
}

function Get-Proxy() {
  return ( Get-ItemProperty -Path 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings' )
}

function Get-InfoJson {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [string]$YtdlPath,
    $SecondaryBaseParameters,
    [switch]$NoPrompt
  )

  $InfoJsonParameters = @($BaseParameters)
  $InfoJsonParameters += $SecondaryBaseParameters
  # --dump-single-json keeps a playlist/channel as one JSON document with an
  # entries array. This avoids trying to parse newline-delimited entry JSON as
  # one document and preserves collection metadata for the GUI and archive.
  $InfoJsonParameters += '--dump-single-json'

  Write-Host 'Getting .info.json ...'
  $stopWatch = [System.Diagnostics.Stopwatch]::StartNew()

  try {
    $result = & $YtdlPath $InfoJsonParameters 2>&1
    $stdout = @($result | Where-Object { $_ -is [string] })
    $stderr = $result | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }
    $ytdlExitCode = $LASTEXITCODE

    $stopWatch.Stop()
    Write-Host "Elapsed: $($stopWatch.Elapsed)" -ForegroundColor Cyan

    if ($stderr -or ($stdout -eq 'null')) {

      $errorText = ($stderr | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
      Write-Warning 'yt-dlp did not return metadata:'
      Write-Host $errorText
      $stdoutText = ($stdout | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
      Write-Warning 'stdout:'
      Write-Host $stdoutText
      
      if ( $AutoRetryInfoJson ) {
        Write-Host 'AutoRetryInfoJson is enabled. Retrying...'
        return Get-InfoJson -YtdlPath $YtdlPath -SecondaryBaseParameters $SecondaryBaseParameters -NoPrompt:$NoPrompt
      }
      if ($NoPrompt) {
        return $null
      }
      $MsgboxResult = [System.Windows.MessageBox]::Show("$errorText`n`nRetry?", 'Yt-ldp Error', 4, 32)
      if ( $MsgboxResult -eq 'Yes') { return Get-InfoJson -YtdlPath $YtdlPath -SecondaryBaseParameters $SecondaryBaseParameters }
      else { return $null }
    }

    if ($stdout) {
      try {
        $InfoJson = ($stdout -join [Environment]::NewLine)
        $null = ConvertFrom-InfoJson $InfoJson
        return $InfoJson
      }
      catch {
        Write-Warning "Failed to parse JSON: $_"
        Write-Host $stdout
        return $null
      }
    }
        


    if (-not $stdout -and -not $stderr) {
      Write-Warning "yt-dlp returned no metadata (exit code: $ytdlExitCode)."
    }
  }
  catch {
    Write-Error "An unexpected error occurred: $_"
  }

  return $null
}

function exitTerminal {
  param ( $pathToJson, $finalFilePath )
  $response = infoJsonOperations $pathToJson $finalFilePath
  if ( $response -eq 'Cancel' ) { exit }
}

function Get-BrowserProfiles {
  $browsers = @{}

  # Helper function for Chromium-based browsers
  function Get-ChromiumProfiles {
    param ($path)
    if (Test-Path $path) {
      $profiles = Get-ChildItem -Path $path -Directory -Filter 'Profile *' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }
      if (Test-Path "$path\Default") {
        # Ensure "Default" is at the beginning
        $profiles = @('Default') + $profiles
      }
      return $profiles
    }
    return $null
  }

  # Firefox
  $firefoxProfilesPath = Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles'
  if (Test-Path $firefoxProfilesPath) {
    $profiles = Get-ChildItem -Path $firefoxProfilesPath -Directory | Select-Object -ExpandProperty Name
    if ($profiles) {
      $browsers.firefox = $profiles
    }
  }

  # Chromium-based browsers
  $browserPaths = @{
    brave   = Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data'
    chrome  = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
    edge    = Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'
    vivaldi = Join-Path $env:LOCALAPPDATA 'Vivaldi\User Data'
    opera   = Join-Path $env:APPDATA 'Opera Software\Opera Stable' # Opera has a different structure
  }

  foreach ($browser in $browserPaths.GetEnumerator()) {
    $profiles = Get-ChromiumProfiles -path $browser.Value
    if ($profiles) {
      $browsers[$browser.Name] = $profiles
    }
  }
    
  # Specific handling for Opera if needed, as it's less standard with profiles
  if ((Test-Path $browserPaths.opera) -and !$browsers.ContainsKey('opera')) {
    $browsers.opera = @('Default') # Assume default profile
  }

  return $browsers
}