$ErrorActionPreference = "Stop"

$Port = if ($args.Count -ge 1) { $args[0] } else { "8080" }
$ServerWinDir = (Resolve-Path (Join-Path $PSScriptRoot "..\blood_server")).Path
$ServerWinSlash = $ServerWinDir -replace "\\", "/"
$ServerWslDir = (wsl -d Ubuntu -- wslpath -a "$ServerWinSlash").Trim()
if ([string]::IsNullOrWhiteSpace($ServerWslDir)) {
    throw "Failed to resolve WSL path for $ServerWinDir"
}

$script = @"
set -euo pipefail
export PATH="\$HOME/.blood/bin:\$PATH"
ROOT="$ServerWslDir"
cd "\$ROOT"
mkdir -p data/uploads
export KUNNASH_PORT="$Port"
echo "Starting Kunnash Blood Sync Server on http://127.0.0.1:$Port ..."
exec ./dist/kunnash-server
"@ -replace "`r", ""

$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script))
wsl -d Ubuntu -- bash -c "echo $b64 | base64 -d | bash"
