$ErrorActionPreference = 'Stop'
if (!$env:OPENAI_API_KEY) {
    $secret = Read-Host 'OpenAI API key (hidden, for this session)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    try { $env:OPENAI_API_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
if (!$env:OPENAI_API_KEY) { throw 'Enter an OpenAI API key.' }
& (Join-Path $PSScriptRoot 'studio.ps1')
