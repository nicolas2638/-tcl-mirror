# Windows PowerShell 5.1 or PowerShell 7. Sends only a signed request. Does not read the screen.
[CmdletBinding()]
param([switch]$Configurer, [switch]$TestLocal)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-CaptureMessage([string]$Secret, [long]$Time, [string]$Nonce) {
    $payload = "CN1|$Time|$Nonce"
    $ascii = [Text.Encoding]::ASCII
    $mac = [Security.Cryptography.HMACSHA256]::new($ascii.GetBytes($Secret))
    try {
        $signature = [BitConverter]::ToString($mac.ComputeHash($ascii.GetBytes($payload))).Replace('-','').ToLowerInvariant()
        return "$payload|$signature"
    } finally { $mac.Dispose() }
}

function Get-WifiAddress([string]$Text) {
    $address = [Net.IPAddress]::Parse($Text)
    $v = $address.GetAddressBytes()
    if ($v.Length -ne 4 -or $address.ToString() -ne $Text -or $v[3] -eq 255 -or
        -not ($v[0] -eq 10 -or ($v[0] -eq 172 -and $v[1] -ge 16 -and $v[1] -le 31) -or
        ($v[0] -eq 192 -and $v[1] -eq 168))) { throw "Utilise l'adresse IPv4 privee de ton iPhone sur le Wi-Fi de la maison." }
    return $address
}

if ($TestLocal) {
    $expected = 'CN1|1800000000|9999aaaa1111bbbb2222cccc3333dddd|f4411adf808d718bd52d56cad520287a10b0e3dacb74421c8bf25ed5acbe5b7c'
    if ((New-CaptureMessage '0123456789ABCDEF0123456789ABCDEF' 1800000000 '9999aaaa1111bbbb2222cccc3333dddd') -cne $expected) {
        throw 'Message de test invalide.'
    }
    $null = Get-WifiAddress '192.168.10.2'
    foreach ($bad in @('10.0.0.255','1.1.1.1','127.0.0.1','192.0.2.1','::1')) {
        $rejected = $false
        try { $null = Get-WifiAddress $bad } catch { $rejected = $true }
        if (-not $rejected) { throw 'Adresse invalide acceptee.' }
    }
    Write-Output 'Tests hors ligne OK'
    return
}

if ($env:OS -ne 'Windows_NT') { throw 'Le compagnon est prevu pour Windows.' }
$folder = Join-Path $env:LOCALAPPDATA 'CaptureNico'
$path = Join-Path $folder 'association.xml'
if ($Configurer) {
    $address = Get-WifiAddress ((Read-Host "Adresse Wi-Fi de l'iPhone").Trim())
    $secret = (Read-Host "Cle de Capture Nico (32 caracteres, avec ou sans espaces)").Replace(' ','').ToUpperInvariant()
    if ($secret -cnotmatch '^[A-F0-9]{32}$') { throw 'Verifie la cle depuis Capture Nico > Commandes.' }
    $null = New-Item -ItemType Directory -Force -Path $folder
    $locked = ConvertTo-SecureString -String $secret -AsPlainText -Force
    [PSCredential]::new($address.ToString(), $locked) | Export-Clixml -LiteralPath $path
    $installed = Join-Path $folder 'CaptureNico.ps1'
    if ($PSCommandPath -ne $installed) { Copy-Item -LiteralPath $PSCommandPath -Destination $installed -Force }
    Write-Host "Dans TRIGGERcmd, cree une commande Capture Nico, en mode Foreground, sans parametres."
    Write-Host "Copie cette ligne dans le champ Command :"
    Write-Host ('powershell.exe -NoProfile -NonInteractive -File "' + $installed + '"')
    return
}
if (-not (Test-Path -LiteralPath $path)) { throw "Lance d'abord Configurer.cmd depuis ton dossier extrait." }
$association = Import-Clixml -LiteralPath $path
$target = Get-WifiAddress $association.UserName
$time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$nonce = [Guid]::NewGuid().ToString('N')
$secret = $association.GetNetworkCredential().Password
$data = [Text.Encoding]::ASCII.GetBytes((New-CaptureMessage $secret $time $nonce))
$udp = [Net.Sockets.UdpClient]::new()
try {
    $udp.Connect($target,49383)
    # Give the person time to return to the foreground on the iPhone. Same nonce each time.
    for ($i=0; $i -lt 12; $i++) {
        $null = $udp.Send($data,$data.Length)
        if ($i -lt 11) { Start-Sleep -Seconds 2 }
    }
    Write-Output "Demande envoyee. Seul l'iPhone peut confirmer le demarrage."
} finally { $udp.Dispose() }
