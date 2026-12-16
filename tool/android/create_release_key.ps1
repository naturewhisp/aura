<#
Crea la chiave che firma l'APK di A.U.R.A. Va eseguito UNA volta, da chi la custodisce.

La password si digita qui: non viene scritta su disco né mostrata. Nel repository finisce
solo l'impronta pubblica del certificato.

-GitHubSecrets copia chiave e password nei segreti degli ambienti di rilascio di GitHub;
si può rieseguire anche da solo, a chiave già creata.
#>
param(
    [string]$KeyStore = "$HOME/.aura-android/aura-release.p12",
    [switch]$GitHubSecrets
)
. "$PSScriptRoot/android_common.ps1"
$keytool = Join-Path (Get-JavaHome) "bin/keytool"

try {
    if (Test-Path $KeyStore) {
        Write-Host "La chiave esiste già e non viene toccata: $KeyStore" -ForegroundColor Yellow
        $env:AURA_ANDROID_KEY_PASSWORD = ConvertFrom-SecureText (Read-Host "Password della chiave" -AsSecureString)
    } else {
        $password = ConvertFrom-SecureText (Read-Host "Scegli una password (almeno 12 caratteri)" -AsSecureString)
        if ($password.Length -lt 12 -or $password -match '[^\x21-\x7E]') {
            throw "Servono almeno 12 caratteri, senza spazi né lettere accentate."
        }
        if ($password -cne (ConvertFrom-SecureText (Read-Host "Ripeti la password" -AsSecureString))) {
            throw "Le due password non coincidono."
        }
        $env:AURA_ANDROID_KEY_PASSWORD = $password
        New-Item -ItemType Directory -Force (Split-Path $KeyStore) | Out-Null
        # Il nome nel certificato è pubblico: nessun dato personale.
        Invoke-Checked "Creazione della chiave" {
            & $keytool -genkeypair -keystore $KeyStore -storetype PKCS12 -alias $AuraKeyAlias `
                -keyalg RSA -keysize 4096 -validity 18250 -dname "CN=A.U.R.A., O=naturewhisp" `
                -storepass:env AURA_ANDROID_KEY_PASSWORD
        } | Out-Null
        Write-Host "Chiave creata: $KeyStore" -ForegroundColor Green
    }

    $pem = (Invoke-Checked "Lettura del certificato (password corretta?)" {
        & $keytool -exportcert -rfc -keystore $KeyStore -alias $AuraKeyAlias `
            -storepass:env AURA_ANDROID_KEY_PASSWORD
    }) -join "`n"
    $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem($pem)
    $fingerprint = $certificate.GetCertHashString('SHA256').ToLower()

    if ((Test-Path $AuraCertificateFile) -and
        (Get-Content $AuraCertificateFile -Raw).Trim() -ne $fingerprint) {
        throw "[FAIL-CLOSED] Questa non è la chiave di A.U.R.A. già dichiarata in $AuraCertificateFile"
    }
    Set-Content $AuraCertificateFile $fingerprint -Encoding ascii
    Write-Host "Impronta pubblica (SHA-256): $fingerprint"

    if ($GitHubSecrets) {
        $encoded = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Resolve-Path $KeyStore)))
        foreach ($environment in 'release-candidate', 'release') {
            Invoke-Checked "Copia della chiave su GitHub" {
                $encoded | gh secret set ANDROID_KEYSTORE_BASE64 --env $environment
            }
            # `--body` mostrerebbe la password tra i processi: passa dallo standard input.
            Invoke-Checked "Copia della password su GitHub" {
                $env:AURA_ANDROID_KEY_PASSWORD | gh secret set ANDROID_KEY_PASSWORD --env $environment
            }
        }
        Write-Host "Segreti salvati negli ambienti release-candidate e release." -ForegroundColor Green
    }
} finally {
    $env:AURA_ANDROID_KEY_PASSWORD = $null
}

Write-Host ""
Write-Host "CONSERVA una copia di questo file e la password in due posti diversi." -ForegroundColor Yellow
Write-Host "Senza, nessun aggiornamento potrà più installarsi sopra l'app già distribuita." -ForegroundColor Yellow
