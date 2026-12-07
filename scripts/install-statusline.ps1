# ============================================================
#  INSTALL STATUSLINE (Windows nativo, sem WSL) - ParisGroup / Imersao IA
#
#  Para quem roda o Claude Code direto no Windows (PowerShell).
#  No Mac, no Linux e no Ubuntu/WSL use o scripts/install-statusline.sh.
#
#  Uso (PowerShell):
#    [Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm https://raw.githubusercontent.com/parisgroup-ai/imersao-ia-setup/main/scripts/install-statusline.ps1 | iex
#
#  O que faz (idempotente):
#    1. Acha o Git Bash (instala o Git para Windows pelo winget se faltar)
#    2. Baixa jq.exe (versao fixa, sha256 conferido) e a statusline em
#       <pasta do Claude>\statusline-pg\
#    3. Testa a barra de verdade pelo Git Bash
#    4. Grava CLAUDE_CODE_GIT_BASH_PATH (usuario) com o caminho testado, para o
#       Claude Code achar o Git Bash e rodar a barra por ele
#    5. Liga o statusLine no settings.json (preserva customizacao existente)
#
#  Mensagens em ASCII de proposito: o Windows PowerShell 5.1 troca acento
#  por lixo quando o script chega por "irm | iex" ou sem BOM.
# ============================================================

& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'   # sem isso o download no PS 5.1 fica muito lento

  $SL_URL = if ($env:SL_URL) { $env:SL_URL } else { 'https://raw.githubusercontent.com/parisgroup-ai/claude-statusline/main/bin/cc-statusline.sh' }
  $JQ_VERSION = '1.8.2'
  $JQ_SHA256 = @{
    'amd64' = 'a6fc67fedaf9128a3309a1e2ebb8b986aeccf70122ee46d2cb4849e423f0c627'
    'arm64' = '083b5377392bc57cf27052b6d20a2d927770683bca844632901ff38b4b7b0ac7'
    'i386'  = 'a99cb668f95bdd788d9ee20529613b115e5d2a0d7f9127ee6976607e878558ba'
  }
  $WSL_GUIDE = 'https://github.com/parisgroup-ai/imersao-ia-setup/blob/main/docs/WINDOWS.md'

  $script:okCount = 0
  $script:errCount = 0
  function Say-Ok([string]$msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green;     $script:okCount++ }
  function Say-Skip([string]$msg) { Write-Host "  [JA OK] $msg" -ForegroundColor Yellow; $script:okCount++ }
  function Say-Err([string]$what, [string]$fix) { Write-Host "  [ERRO] $what - $fix" -ForegroundColor Red; $script:errCount++ }
  function Say-Info([string]$msg) { Write-Host "  -> $msg" -ForegroundColor Cyan }

  function Finish {
    Write-Host ''
    Write-Host '------------------------------------------------------------' -ForegroundColor Cyan
    Write-Host "  $($script:okCount) OK  |  $($script:errCount) erro(s)"
    if ($script:errCount -eq 0) {
      Write-Host '  Statusline pronta. Feche TODAS as janelas do terminal (e o Claude Code) e abra de novo.' -ForegroundColor Green
    } else {
      Write-Host '  Resolva os [ERRO] acima e rode de novo.' -ForegroundColor Yellow
      Write-Host "  Alternativa com suporte dos mentores (WSL): $WSL_GUIDE"
    }
  }

  function To-Fwd([string]$p) { return ($p -replace '\\', '/') }

  # Texto sem BOM e com LF: o bash nao aceita BOM nem CRLF em script.
  function Write-Utf8NoBom([string]$path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
  }

  function Download([string]$url, [string]$dest) {
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
    if (-not (Test-Path -LiteralPath $dest) -or (Get-Item -LiteralPath $dest).Length -eq 0) {
      throw "download vazio: $url"
    }
  }

  function Find-GitBash([string[]]$exclude = @()) {
    $candidates = @()
    if ($env:CLAUDE_CODE_GIT_BASH_PATH) { $candidates += $env:CLAUDE_CODE_GIT_BASH_PATH }
    $savedBash = [Environment]::GetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', 'User')
    if ($savedBash) { $candidates += $savedBash }
    if ($env:ProgramFiles)              { $candidates += (Join-Path $env:ProgramFiles 'Git\bin\bash.exe') }
    if (${env:ProgramFiles(x86)})       { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe') }
    if ($env:LOCALAPPDATA)              { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Git\bin\bash.exe') }
    if ($env:USERPROFILE)               { $candidates += (Join-Path $env:USERPROFILE 'scoop\apps\git\current\bin\bash.exe') }
    $git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
      # git.exe fica em <Git>\cmd ou em <Git>\mingw64\bin
      $d = Split-Path -Parent $git.Source
      $candidates += (Join-Path (Split-Path -Parent $d) 'bin\bash.exe')
      $candidates += (Join-Path (Split-Path -Parent (Split-Path -Parent $d)) 'bin\bash.exe')
    }
    foreach ($c in ($candidates | Select-Object -Unique)) {
      if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) {
        $resolved = (Resolve-Path -LiteralPath $c).Path
        if ($exclude -contains $resolved) { continue }
        $version = Invoke-Bash $resolved @('--noprofile', '--norc', '-c', 'uname -s')
        if ($version -match '^(MINGW(32|64)?|MSYS)_NT-') { return $resolved }
      }
      if ($c -eq $env:CLAUDE_CODE_GIT_BASH_PATH -or $c -eq $savedBash) {
        Say-Info "Git Bash configurado indisponivel: $c. Procurando outra instalacao."
      }
    }
    return $null
  }

  # Roda o bash com stdin opcional e devolve stdout como texto.
  # ErrorAction local = Continue: no PS 5.1, stderr de programa nativo com 'Stop' vira excecao.
  function Invoke-Bash([string]$bash, [string[]]$bashArgs, [string]$stdin) {
    $ErrorActionPreference = 'Continue'
    try {
      if ($PSBoundParameters.ContainsKey('stdin')) {
        $out = $stdin | & $bash @bashArgs 2>$null
      } else {
        $out = & $bash @bashArgs 2>$null
      }
      if ($LASTEXITCODE -ne 0) { return '' }
      return (($out | Out-String).Trim())
    } catch {
      return ''
    }
  }

  Write-Host ''
  Write-Host '=== Imersao IA - instalar statusline do Claude Code (Windows nativo) ===' -ForegroundColor Cyan
  Write-Host ''

  # --- ambiente ---
  $onWindows = ($env:OS -eq 'Windows_NT')
  if (-not $onWindows) {
    Say-Err 'Ambiente' 'este instalador e so para Windows. No Mac/Linux/WSL: curl -fsSL https://raw.githubusercontent.com/parisgroup-ai/imersao-ia-setup/main/scripts/install-statusline.sh | bash'
    Finish; return
  }
  if (-not $env:USERPROFILE) {
    Say-Err 'Ambiente' 'variavel USERPROFILE vazia'
    Finish; return
  }
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

  $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
  $slDir     = Join-Path $claudeDir 'statusline-pg'
  $settings  = Join-Path $claudeDir 'settings.json'
  $slScript  = Join-Path $slDir 'cc-statusline.sh'
  $runner    = Join-Path $slDir 'run.sh'
  $jqExe     = Join-Path $slDir 'jq-win.exe'
  Say-Info 'Perfil: Windows nativo (sem WSL)'
  Say-Info "Pasta: $slDir"

  if ($slDir.Contains("'")) {
    Say-Err 'Pasta' "o caminho tem aspas simples ('), que este instalador nao suporta. Use o guia do WSL: $WSL_GUIDE"
    Finish; return
  }
  New-Item -ItemType Directory -Force -Path $slDir | Out-Null

  # --- 1. Git Bash (a statusline e um script bash) ---
  $bash = Find-GitBash
  if ($bash) {
    Say-Skip "Git Bash ($bash)"
  } else {
    if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
      Say-Info 'Instalando o Git para Windows pelo winget (pode pedir confirmacao)...'
      $ErrorActionPreference = 'Continue'
      try { & winget.exe install --id Git.Git --scope user -e --source winget --accept-source-agreements --accept-package-agreements | Out-Null } catch { }
      $ErrorActionPreference = 'Stop'
      $bash = Find-GitBash
    }
    if ($bash) {
      Say-Ok "Git Bash ($bash)"
    } else {
      Say-Err 'Git Bash' 'use o PortableGit para seu usuario (https://git-scm.com/downloads/win), defina CLAUDE_CODE_GIT_BASH_PATH para bin\bash.exe da pasta extraida, feche e reabra o PowerShell e rode este comando de novo'
      Finish; return
    }
  }

  $stage = Join-Path $slDir ([guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $stage | Out-Null
  try {
    # --- 2. jq (versao fixa; o jq.exe nativo precisa do -b, senao devolve CRLF e suja a barra) ---
    $arch = 'amd64'
    $procArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($procArch -eq 'ARM64') { $arch = 'arm64' } elseif ($procArch -eq 'x86') { $arch = 'i386' }
    $jqWant = $JQ_SHA256[$arch]
    $jqHave = ''
    if (Test-Path -LiteralPath $jqExe -PathType Leaf) { $jqHave = (Get-FileHash -LiteralPath $jqExe -Algorithm SHA256).Hash.ToLower() }
    if ($jqHave -eq $jqWant) {
      Copy-Item -LiteralPath $jqExe -Destination (Join-Path $stage 'jq-win.exe')
      Say-Skip "jq $JQ_VERSION ($arch)"
    } else {
      $jqUrl = "https://github.com/jqlang/jq/releases/download/jq-$JQ_VERSION/jq-windows-$arch.exe"
      Say-Info "Baixando jq $JQ_VERSION ($arch)..."
      $tmp = Join-Path $stage 'jq-win.exe'
      try {
        Download $jqUrl $tmp
        $got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()
        if ($got -ne $jqWant) { throw "sha256 nao confere (esperado $jqWant, veio $got)" }
        Say-Ok "jq $JQ_VERSION ($arch)"
      } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Say-Err 'jq' "download falhou ($($_.Exception.Message)). Verifique a rede e rode de novo"
        Finish; return
      }
    }
    # Atalho "jq" que a statusline enxerga no PATH: chama o jq.exe com -b (sem CRLF).
    Write-Utf8NoBom (Join-Path $stage 'jq') "#!/usr/bin/env bash`nexec `"`${BASH_SOURCE[0]%/*}/jq-win.exe`" -b `"`$@`"`n"

    # --- 3. statusline + runner ---
    Say-Info "Baixando statusline de $SL_URL ..."
    $tmp = Join-Path $stage 'cc-statusline.sh'
    try {
      Download $SL_URL $tmp
    } catch {
      Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $slScript -PathType Leaf) {
        Copy-Item -LiteralPath $slScript -Destination $tmp
        Say-Info 'Download falhou; mantendo a statusline que ja estava instalada.'
      } else {
        Say-Err 'download' "nao consegui baixar a statusline ($($_.Exception.Message)). Verifique a rede e rode de novo"
        Finish; return
      }
    }
    $runnerText = @'
#!/usr/bin/env bash
# Runner da statusline ParisGroup no Windows nativo (Git Bash).
# Gerado por scripts/install-statusline.ps1 (imersao-ia-setup). Nao edite: rode o instalador de novo.
d="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
PATH="$d:$PATH"
export PATH
if [ "${1:-}" = "--selftest" ]; then
  # jq precisa responder sem CR no fim (jq.exe nativo sem -b devolve CRLF)
  v="$(printf '{"a":"ok"}' | jq -r .a 2>/dev/null)" || exit 1
  if [ "$v" = "ok" ]; then echo "selftest-ok"; else echo "selftest-falhou"; fi
  exit 0
fi
exec bash "$d/cc-statusline.sh"
'@
    Write-Utf8NoBom (Join-Path $stage 'run.sh') (($runnerText -replace "`r`n", "`n") + "`n")

    # --- smoke real pelo Git Bash ---
    $runnerFwd = To-Fwd (Join-Path $stage 'run.sh')
    $smokeJson = '{"model":{"display_name":"x"},"cwd":"C:/","workspace":{"current_dir":"C:/"},"cost":{"total_cost_usd":0}}'
    $tried = @()
    while ($bash) {
      $selftest = Invoke-Bash $bash @($runnerFwd, '--selftest')
      if ($selftest -eq 'selftest-ok') {
        $smokeOut = Invoke-Bash -bash $bash -bashArgs @($runnerFwd) -stdin $smokeJson
        if ($smokeOut -and $smokeOut -notmatch '\[install jq\]') { break }
      }
      $tried += $bash
      $bash = Find-GitBash -exclude $tried
    }
    if (-not $bash) {
      Say-Err 'smoke' 'nenhum Git Bash conseguiu rodar jq e a barra. Mande este erro para o mentor'
      Finish; return
    }
    $published = @()
    try {
      foreach ($name in @('jq-win.exe', 'jq', 'cc-statusline.sh', 'run.sh')) {
        $candidate = Join-Path $stage $name
        $installed = Join-Path $slDir $name
        if ([IO.File]::Exists($installed)) {
          if ((Get-FileHash -LiteralPath $candidate).Hash -ne (Get-FileHash -LiteralPath $installed).Hash) {
            [IO.File]::Replace($candidate, $installed, (Join-Path $stage "$name.previous"))
          } else { continue }
        } else {
          [IO.File]::Move($candidate, $installed)
        }
        $published += $name
      }
    } catch {
      foreach ($name in $published) {
        $installed = Join-Path $slDir $name
        $previous = Join-Path $stage "$name.previous"
        if ([IO.File]::Exists($previous)) {
          [IO.File]::Replace($previous, $installed, (Join-Path $stage "$name.rejected"))
        } else {
          [IO.File]::Delete($installed)
        }
      }
      Say-Err 'Instalacao' "nao consegui publicar a barra: $($_.Exception.Message)"
      Finish; return
    }
  } finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
  }
  $runnerFwd = To-Fwd $runner
  Say-Ok "claude-statusline -> $slDir"

  # --- 4. Claude Code precisa achar o Git Bash; sem ele roda a barra pelo PowerShell, onde 'bash' nao existe ---
  $gbUser = [Environment]::GetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', 'User')
  if ($gbUser -eq $bash) {
    Say-Skip 'CLAUDE_CODE_GIT_BASH_PATH ja definida (preservada)'
  } else {
    try {
      [Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $bash, 'User')
      Say-Ok "CLAUDE_CODE_GIT_BASH_PATH = $bash"
    } catch {
      Say-Err 'CLAUDE_CODE_GIT_BASH_PATH' "nao consegui gravar ($($_.Exception.Message)). Defina a variavel de usuario CLAUDE_CODE_GIT_BASH_PATH = $bash"
      Finish; return
    }
  }

  $env:CLAUDE_CODE_GIT_BASH_PATH = $bash

  # --- 5. settings.json (insere so a chave statusLine; o resto do arquivo fica byte a byte igual) ---
  $command = "bash '$runnerFwd'"
  $commandJson = '"' + ($command -replace '\\', '\\' -replace '"', '\"') + '"'
  $manual = "adicione manualmente em $settings : `"statusLine`": {`"type`":`"command`",`"command`":$commandJson}"
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  try {
    $text = ''
    if (Test-Path -LiteralPath $settings -PathType Leaf) { $text = [System.IO.File]::ReadAllText($settings, $utf8) }
    if (-not $text.Trim()) { $text = '{}' }

    $obj = $text | ConvertFrom-Json
    if ($obj -isnot [System.Management.Automation.PSCustomObject]) { throw 'settings.json nao e um objeto JSON' }
    $props = @($obj.PSObject.Properties | ForEach-Object { $_.Name })

    if ($props -contains 'statusLine') {
      $cur = ''
      try { $cur = [string]$obj.statusLine.command } catch { }
      if ($cur -eq $command) {
        Say-Skip 'statusLine ja ligada no settings.json'
      } else {
        Say-Skip 'statusLine ja existe em settings.json (preservada)'
        Say-Info "Para trocar pela barra da ParisGroup, apague a chave statusLine de $settings e rode de novo."
      }
    } else {
      $brace = $text.IndexOf('{')
      if ($brace -lt 0) { throw 'settings.json sem chave de abertura' }
      $entry = "`n  `"statusLine`": {`"type`": `"command`", `"command`": $commandJson}"
      if ($props.Count -gt 0) { $entry += ',' } else { $entry += "`n" }
      $newText = $text.Substring(0, $brace + 1) + $entry + $text.Substring($brace + 1)

      # valida ANTES de gravar: tem que continuar JSON e trazer exatamente o comando esperado
      $check = $newText | ConvertFrom-Json
      if ([string]$check.statusLine.command -ne $command) { throw 'validacao do settings.json falhou' }
      foreach ($p in $props) {
        if (@($check.PSObject.Properties | ForEach-Object { $_.Name }) -notcontains $p) { throw "validacao: a chave $p sumiu" }
      }

      if (Test-Path -LiteralPath $settings -PathType Leaf) {
        Copy-Item -LiteralPath $settings -Destination "$settings.bak-statusline" -Force
      }
      # grava numa copia e troca no fim: uma falha no meio nao corta o settings.json
      $tmpSettings = "$settings.tmp-statusline"
      [System.IO.File]::WriteAllText($tmpSettings, $newText, $utf8)
      Move-Item -LiteralPath $tmpSettings -Destination $settings -Force
      Say-Ok 'statusLine ligada no settings.json'
    }
  } catch {
    Remove-Item -LiteralPath "$settings.tmp-statusline" -Force -ErrorAction SilentlyContinue
    $bakNote = ''
    if (Test-Path -LiteralPath "$settings.bak-statusline" -PathType Leaf) { $bakNote = " (copia de seguranca: $settings.bak-statusline)" }
    Say-Err 'settings.json' "$($_.Exception.Message)$bakNote. $manual"
  }

  Finish
}
