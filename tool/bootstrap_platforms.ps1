param(
  [string]$Platforms = "android,ios,windows,macos,linux"
)
$ErrorActionPreference = "Stop"
flutter create --platforms=$Platforms --project-name kasheer --org com.kasheer .
if ($Platforms.Contains("android")) {
  $manifest = "android/app/src/main/AndroidManifest.xml"
  if (-not (Test-Path $manifest)) { throw "Android manifest was not generated." }
  [xml]$xml = Get-Content -Raw $manifest
  $androidNs = "http://schemas.android.com/apk/res/android"
  $existing = $xml.manifest.SelectNodes("uses-permission") | Where-Object {
    $_.GetAttribute("name", $androidNs) -eq "android.permission.INTERNET"
  }
  if (-not $existing) {
    $permission = $xml.CreateElement("uses-permission")
    $permission.SetAttribute("name", $androidNs, "android.permission.INTERNET")
    $application = $xml.manifest.application
    [void]$xml.manifest.InsertBefore($permission, $application)
    $xml.Save((Resolve-Path $manifest))
  }
}
