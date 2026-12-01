# Tests for Code-It-Defaults.ps1, and for how Code-It.ps1 uses what it saves.
#
# No container runtime is required: the launcher tests place a stub `docker` on the
# PATH and run Code-It.ps1 with -dryRun, asserting on the printed run command.
# Interactive scenarios pipe answers to the child pwsh's Read-Host.
# Run with:
#   pwsh -NoProfile -File tests/Test-CodeItDefaults.ps1

$ErrorActionPreference = 'Continue'

$testsDir      = $PSScriptRoot
$scriptDir     = Split-Path $testsDir -Parent
$defaults      = Join-Path $scriptDir 'Code-It-Defaults.ps1'
$codeIt        = Join-Path $scriptDir 'Code-It.ps1'
# Find a pwsh that actually runs (the first one on the PATH may be a build for the
# wrong architecture, e.g. an x64 pwsh on an arm64 host).
function Test-PwshWorks([string]$exe) {
    if (-not $exe -or -not (Test-Path $exe)) { return $false }
    try { $null = & $exe -NoProfile -Command 'exit 0' 2>$null; return ($LASTEXITCODE -eq 0) } catch { return $false }
}
$pwshExe = @($env:CODE_IT_TEST_PWSH, (Get-Command pwsh -EA Silent).Source, "$HOME/.local/bin/pwsh", "$HOME/.dotnet/tools/pwsh") |
    Where-Object { Test-PwshWorks $_ } | Select-Object -First 1
if (-not $pwshExe) { throw "No working pwsh found to run test scenarios" }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) "code-it-defaults-tests-$PID"
$null = New-Item -ItemType Directory -Force -Path $tmp

$script:pass = 0
$script:fail = 0

function Assert([string]$desc, [bool]$ok) {
    if ($ok) { "  ok: $desc";   $script:pass++ }
    else     { "  FAIL: $desc"; $script:fail++ }
}

function Assert-Contains([string]$desc, [string]$haystack, [string]$needle) {
    Assert "$desc" ($haystack.Contains($needle))
}

# Stub docker on the PATH (a .cmd shim on Windows, an sh script elsewhere). It lists
# one superset image and answers label queries with dotnet,node.
$onWindows = ($env:OS -eq 'Windows_NT')
$stubDocker = Join-Path $tmp 'stub-docker'
$null = New-Item -ItemType Directory -Force -Path $stubDocker
if ($onWindows) {
    Set-Content -Path (Join-Path $stubDocker 'docker.cmd') -Value @'
@echo off
if "%~1"=="images" echo code-it-alpine-dotnet-node:latest& goto :eof
if "%~1"=="image" if "%~2"=="inspect" echo dotnet,node& goto :eof
echo stub docker: %*
'@
} else {
    Set-Content -Path (Join-Path $stubDocker 'docker') -Value @'
#!/bin/sh
case "$1" in
    images) echo "code-it-alpine-dotnet-node:latest" ;;
    image)  case "$*" in *code-it.agent-binaries*) echo "" ;; *code-it.agents*) echo "" ;; *) echo "dotnet,node" ;; esac ;;
    *)      echo "stub docker: $*" ;;
esac
'@
    chmod +x (Join-Path $stubDocker 'docker')
}

$sep = [System.IO.Path]::PathSeparator
$origPath = $env:PATH
# Run each scenario in a child pwsh so `exit` in the scripts is isolated.
function Invoke-Scenario([string]$command, [string]$path) {
    $env:PATH = $path
    try {
        $out = & $pwshExe -NoProfile -Command $command 2>&1 | Out-String
        return @{ out = $out; code = $LASTEXITCODE }
    } finally {
        $env:PATH = $origPath
    }
}

# Run a scenario with lines piped to the script's Read-Host answers
function Invoke-ScenarioWithAnswers([string]$command, [string]$path, [string[]]$answers) {
    $env:PATH = $path
    try {
        $out = ($answers -join "`n") | & $pwshExe -NoProfile -Command $command 2>&1 | Out-String
        return @{ out = $out; code = $LASTEXITCODE }
    } finally {
        $env:PATH = $origPath
    }
}

$stubPath = "$stubDocker$sep$origPath"

# ---------------------------------------------------------------------------
"1. -help exits 0 and documents the options"
$r = Invoke-Scenario "& '$defaults' -help" $stubPath
Assert "-help exit code 0" ($r.code -eq 0)
Assert-Contains "-help shows the synopsis" $r.out 'Sets the defaults Code-It uses'
Assert-Contains "-help has a PARAMETERS section" $r.out 'PARAMETERS'
Assert-Contains "-help documents -agent" $r.out '-agent <String>'
Assert-Contains "-help documents -model" $r.out '-model <String[]>'
Assert-Contains "-help documents -toolchain" $r.out '-toolchain <String>'
Assert-Contains "-help documents -show" $r.out '-show'
Assert-Contains "-help documents -refreshModels" $r.out '-refreshModels'

# A refresh on its own asks nothing (-dryRun, so nothing is fetched)
$saveRefresh = Join-Path $tmp 'refresh-alone'; $null = New-Item -ItemType Directory -Force -Path $saveRefresh
$rRefresh = Invoke-Scenario "& '$defaults' -saveDir '$saveRefresh' -refreshModels -dryRun" $stubPath
Assert "-refreshModels -dryRun exit code 0" ($rRefresh.code -eq 0)
Assert-Contains "-refreshModels -dryRun says what it would fetch" $rRefresh.out 'would fetch'
Assert "-refreshModels on its own asks nothing" (-not $rRefresh.out.Contains('Choose '))
Assert-Contains "-help documents -dryRun" $r.out '-dryRun'

# ---------------------------------------------------------------------------
"2. -show with no defaults"
$save = Join-Path $tmp 'show'; $null = New-Item -ItemType Directory -Force -Path $save
$r = Invoke-Scenario "& '$defaults' -show -saveDir '$save'" $stubPath
Assert "-show exit code 0" ($r.code -eq 0)
Assert-Contains "-show says none saved yet" $r.out 'No defaults saved yet'

# ---------------------------------------------------------------------------
"3. -agent sets the default agent; unknown agents fail"
$save = Join-Path $tmp 'agent'; $null = New-Item -ItemType Directory -Force -Path $save
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -agent claude" $stubPath
Assert "-agent exit code 0" ($r.code -eq 0)
Assert-Contains "-agent reports it" $r.out 'Default agent: claude'
Assert "defaults file records the agent" ((Get-Content "$save/defaults") -contains 'default-agent=claude')
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -agent nope" $stubPath
Assert "unknown agent fails" ($r.code -ne 0)
Assert "unknown agent saves nothing" ((Get-Content "$save/defaults") -notcontains 'default-agent=nope')

# ---------------------------------------------------------------------------
"4. -toolchain resolves aliases; unknown toolchains fail"
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -toolchain 'ts-node,bun'" $stubPath
Assert "-toolchain exit code 0" ($r.code -eq 0)
Assert "defaults records the canonical names" ((Get-Content "$save/defaults") -contains 'default-toolchain=node,bun')
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -toolchain pv-node" $stubPath
Assert "unknown toolchain fails" ($r.code -ne 0)

# ---------------------------------------------------------------------------
"5. -model writes each agent's own config under the save dir"
# Reusing $save, which has the agent and toolchain set above, so -show lists them
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -model 'claude=opus','opencode=zhipuai/glm-4.6'" $stubPath
Assert "-model exit code 0" ($r.code -eq 0)
$c = Get-Content "$save/defaults"
Assert "defaults records claude's model" ($c -contains 'model.claude=opus')
Assert "defaults records opencode's model" ($c -contains 'model.opencode=zhipuai/glm-4.6')
Assert "claude settings get the model key" ((Get-Content "$save/.claude/settings.json" -Raw | ConvertFrom-Json).model -eq 'opus')
$ocConfig = "$save/opencode-v2/.config/opencode/opencode.json"
Assert "opencode config, under its save subdir, gets the model key" `
    ((Get-Content $ocConfig -Raw | ConvertFrom-Json).model -eq 'zhipuai/glm-4.6')

# Models survive a round-trip into an existing, other-keyed config
$null = New-Item -ItemType Directory -Force -Path (Split-Path $ocConfig), "$save/.claude"
Copy-Item "$scriptDir/agents/opencode/default-config/.config/opencode/opencode.json" $ocConfig
Copy-Item "$scriptDir/agents/claude/default-config/.claude/settings.json" "$save/.claude/settings.json"
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -model 'opencode=openai/gpt-5','claude=claude-opus-4-5'" $stubPath
Assert "model round-trip exit code 0" ($r.code -eq 0)
$rtConfig = Get-Content $ocConfig -Raw | ConvertFrom-Json
Assert "other opencode config keys survive" ($null -ne $rtConfig.'$schema' -and $null -ne $rtConfig.permissions)
Assert "opencode model set in existing config" ($rtConfig.model -eq 'openai/gpt-5')
$rtSettings = Get-Content "$save/.claude/settings.json" -Raw | ConvertFrom-Json
Assert "other claude settings keys survive" ($rtSettings.permissions.defaultMode -eq 'bypassPermissions')
Assert "claude model set in existing settings" ($rtSettings.model -eq 'claude-opus-4-5')

# The bundled catalog is parseable
$catalog = @(Get-Content (Join-Path $scriptDir 'lib/models.txt') | Where-Object { $_ -and $_ -notmatch '^\s*#' })
Assert "lib/models.txt has models" ($catalog.Count -gt 0)
Assert "lib/models.txt entries are provider/model" (@($catalog | Where-Object { $_ -notmatch '^[a-z0-9][a-z0-9.-]*/[a-z0-9][a-z0-9.-]*$' }).Count -eq 0)
Assert "lib/models.txt says which models opencode-go serves" (@($catalog | Where-Object { $_ -like 'opencode-go/*' }).Count -gt 0)

# -show lists them
$r = Invoke-Scenario "& '$defaults' -show -saveDir '$save'" $stubPath
Assert-Contains "-show lists the agent" $r.out 'default agent:'
Assert-Contains "-show lists the toolchain" $r.out 'default toolchain:'
Assert-Contains "-show lists a model" $r.out 'model for claude:'

# ---------------------------------------------------------------------------
"6. -model AGENT= clears the model; bad specs fail"
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -model 'claude='" $stubPath
Assert "clearing a model exits 0" ($r.code -eq 0)
Assert "cleared model removed from claude settings" `
    ($null -eq (Get-Content "$save/.claude/settings.json" -Raw | ConvertFrom-Json).PSObject.Properties['model'])
Assert "cleared model removed from the defaults file" `
    (@(Get-Content "$save/defaults") -notcontains 'model.claude=claude-opus-4-5')
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -model 'opencode'" $stubPath
Assert "-model without AGENT= fails" ($r.code -ne 0)
$r = Invoke-Scenario "& '$defaults' -saveDir '$save' -model 'nope=x'" $stubPath
Assert "-model of an unknown agent fails" ($r.code -ne 0)

# ---------------------------------------------------------------------------
"7. -dryRun writes nothing"
$saveDry = Join-Path $tmp 'dry'; $null = New-Item -ItemType Directory -Force -Path $saveDry
$r = Invoke-Scenario "& '$defaults' -saveDir '$saveDry' -dryRun -agent claude -toolchain 'node,bun' -model 'opencode=x/y'" $stubPath
Assert "-dryRun exit code 0" ($r.code -eq 0)
Assert-Contains "-dryRun says what it would set" $r.out 'would set'
Assert "-dryRun wrote no files" (@(Get-ChildItem $saveDry -Recurse -File).Count -eq 0)

# ---------------------------------------------------------------------------
"8. Interactive: picks by number, blanks keep, none clears"
$saveInt = Join-Path $tmp 'interactive'; $null = New-Item -ItemType Directory -Force -Path $saveInt
# Agents are listed alphabetically: antigravity-cli, claude, codex, opencode; model
# questions follow that list (codex has none, so it is skipped). The toolchains
# are listed as Code-It-Build lists them: bun, dotnet, node, powershell, python.
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveInt'" $stubPath @('2', '', '', '', 'node,python')
Assert "interactive exit code 0" ($r.code -eq 0)
Assert "agent answered by number is claude" ((Get-Content "$saveInt/defaults") -contains 'default-agent=claude')
Assert "toolchain answered by name" ((Get-Content "$saveInt/defaults") -contains 'default-toolchain=node,python')
Assert "blank model answer keeps (creates nothing)" (-not (Test-Path "$saveInt/.claude/settings.json"))
# (answer by name so the scenario does not depend on the agent order)
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveInt'" $stubPath @('opencode', '', '', 'my-favourite-model', 'node')
Assert "second interactive run exit code 0" ($r.code -eq 0)
Assert "agent answered as a name" ((Get-Content "$saveInt/defaults") -contains 'default-agent=opencode')
Assert "a free-text model is accepted" ((Get-Content "$saveInt/defaults") -contains 'model.opencode=my-favourite-model')
Assert "kept model is not overwritten" (-not (Get-Content "$saveInt/defaults" -Raw).Contains("model.claude="))
Assert-Contains "the interactive picker lists the bundled catalog" $r.out 'anthropic/claude-opus-5-5'
Assert-Contains "claude's list offers bare aliases" $r.out "  1) opus"
# The opencode list prefers opencode-go's models; Claude Code's keeps
# Anthropic's bare names, which is all it takes
Assert-Contains "the opencode picker offers opencode-go's models under opencode-go" $r.out 'opencode-go/glm-5.3'
Assert "a model opencode-go serves is not also offered under its other provider" `
    (@($r.out -split "`r?`n" | Where-Object { $_ -match '^\s+\d+\) zai/glm-5\.3$' }).Count -eq 0)
Assert "a model opencode-go does not serve keeps its provider" `
    (@($r.out -split "`r?`n" | Where-Object { $_ -match '^\s+\d+\) zai/glm-5\.3-flashx$' }).Count -gt 0)
Assert "claude's list keeps Anthropic's models without the prefix" `
    (@($r.out -split "`r?`n" | Where-Object { $_ -match '^\s+\d+\) claude-sonnet-5-5$' }).Count -gt 0)
# Antigravity CLI saves its model by label: its picker offers its own list, from
# agents/antigravity-cli/models.txt, and nothing from the provider/model catalog
$agyOut = @($r.out -split "`r?`n" | ForEach-Object -Begin { $in = $false } -Process {
    if ($_ -like 'Default model for antigravity-cli*') { $in = $true }
    elseif ($_ -like 'Default model for *') { $in = $false }
    if ($in) { $_ }
})
Assert "the antigravity-cli picker offers agy's own model labels" `
    (@($agyOut | Where-Object { $_ -match '^\s+\d+\) Gemini 4 Neon \(Medium\)$' }).Count -gt 0)
Assert "the antigravity-cli picker offers no provider/model ids" `
    (@($agyOut | Where-Object { $_ -match '^\s+\d+\) [^ ]+/[^ ]+$' }).Count -eq 0)
$saveAgy = Join-Path $tmp 'interactive-agy'; $null = New-Item -ItemType Directory -Force -Path $saveAgy
$null = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveAgy'" $stubPath @('', '2', '', '', 'node')
Assert "an antigravity-cli model picked by number is saved by its label in its settings" `
    ((Get-Content "$saveAgy/.gemini/antigravity-cli/settings.json" -Raw | ConvertFrom-Json).model -eq 'Gemini 4 Neon (Medium)')
Assert "the antigravity-cli label is recorded in the defaults" `
    ((Get-Content "$saveAgy/defaults") -contains 'model.antigravity-cli=Gemini 4 Neon (Medium)')
# The agents' aliases name them here too, and their own names are saved
$saveAlias = Join-Path $tmp 'alias'; $null = New-Item -ItemType Directory -Force -Path $saveAlias
$r = Invoke-Scenario "& '$defaults' -saveDir '$saveAlias' -agent agy -model 'oc=x/y'" $stubPath
Assert "-agent and -model take the agents' aliases" ($r.code -eq 0)
Assert "-agent agy saves antigravity-cli" ((Get-Content "$saveAlias/defaults") -contains 'default-agent=antigravity-cli')
Assert "-model oc= sets opencode's model" ((Get-Content "$saveAlias/defaults") -contains 'model.opencode=x/y')
# The prompts' brackets hold only the default; 'none' is offered on the line above,
# a model's default is none until one is chosen, and each says where to edit it
$saveUi = Join-Path $tmp 'interactive-ui'; $null = New-Item -ItemType Directory -Force -Path $saveUi
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveUi'" $stubPath @('', '', 'sonnet', '', 'node')
Assert-Contains "the agent prompt offers 'none' on the line above" $r.out "'none' for no default agent."
Assert-Contains "a model not yet chosen defaults to none" $r.out "Choose model for claude [none]"
Assert-Contains "the model prompt offers 'none' on the line above" $r.out "'none' for no default model for claude."
Assert-Contains "each model question says where to edit it" $r.out "Edit the model for claude in $(Join-Path $saveUi '.claude/settings.json')."
Assert "no prompt lists none inside its brackets" (-not $r.out.Contains(', or none]') -and -not $r.out.Contains("'none' clears]"))
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveUi'" $stubPath @('', '', '', '', 'node')
Assert-Contains "a chosen model is the default" $r.out "Choose model for claude [sonnet]"
# Model questions follow the agent list (codex has none, so it is skipped):
# antigravity-cli, then claude, then opencode
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$saveInt'" $stubPath @('9', '', 'sonnet', 'none', 'none')
Assert "third interactive run exit code 0" ($r.code -eq 0)
Assert "out-of-range number keeps the saved agent" ((Get-Content "$saveInt/defaults") -contains 'default-agent=opencode')
Assert "'sonnet' is accepted for claude" ((Get-Content "$saveInt/defaults") -contains 'model.claude=sonnet')
Assert "'none' clears a model" `
    (-not (Get-Content "$saveInt/defaults" -Raw).Contains("model.opencode="))
Assert "'none' clears the model from the agent's config" `
    ($null -eq (Get-Content "$saveInt/opencode-v2/.config/opencode/opencode.json" -Raw | ConvertFrom-Json).PSObject.Properties['model'])
Assert "'none' clears the toolchain" `
    (-not (Get-Content "$saveInt/defaults" -Raw).Contains("default-toolchain="))

# ---------------------------------------------------------------------------
"9. Code-It uses the saved defaults; its own options win"
$d = Join-Path $tmp 'launcher'; $null = New-Item -ItemType Directory -Force -Path $d
Set-Content -Path "$d/defaults" -Value "default-agent=claude`ndefault-toolchain=node`nmodel.opencode=y/z`n"

$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "launches the saved agent" $r.out 'CODE_AGENT="claude"'
Assert-Contains "says the toolchain came from defaults" $r.out 'Using saved default toolchain: node'
Assert-Contains "uses an image whose label contains the default toolchain" $r.out "'code-it-alpine-node' does not exist; using 'code-it-alpine-dotnet-node'"

$r = Invoke-Scenario "& '$codeIt' -o -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "-opencode beats the saved agent" $r.out 'CODE_AGENT="opencode"'

$r = Invoke-Scenario "& '$codeIt' -c -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "-claude launches claude" $r.out 'CODE_AGENT="claude"'
Assert-Contains "claude's state is mounted" $r.out '.claude'

$r = Invoke-Scenario "& '$codeIt' -agy -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "-agy beats the saved agent" $r.out 'CODE_AGENT="antigravity-cli"'

$r = Invoke-Scenario "& '$codeIt' -toolchain dotnet -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert "-toolchain beats the saved default" (-not $r.out.Contains('saved default toolchain'))
Assert-Contains "-toolchain derives the image" $r.out 'code-it-alpine-dotnet'

$r = Invoke-Scenario "& '$codeIt' -image code-it-alpine-custom -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert "-image beats the saved default" (-not $r.out.Contains('saved default toolchain'))

# A remembered image does not override the default toolchain (Spec 09's heuristic)
Set-Content -Path "$d/image-history" -Value '20260101 code-it-alpine-dotnet-node'
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "the saved default beats the remembered-image heuristic" $r.out 'Using saved default toolchain: node'

# Unknown saved agents error like unknown -agent
Set-Content -Path "$d/defaults" -Value 'default-agent=ghost'
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "unknown saved agent warns" $r.out "Unknown agent 'ghost'"

# Without a relevant default, everything is as before
Remove-Item "$d/defaults"
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$d'" $stubPath
Assert-Contains "no defaults: opencode" $r.out 'CODE_AGENT="opencode"'
Assert "no defaults: no toolchain note" (-not $r.out.Contains('saved default toolchain'))

# ---------------------------------------------------------------------------
"10. A save dir that does not exist yet; -show names the model files; the agent switch says so"

# Saving must create the save dir: on a machine Code-It has not run on yet, it is absent
$fresh = Join-Path $tmp 'fresh-save'
$r = Invoke-Scenario "& '$defaults' -saveDir '$fresh' -agent opencode -toolchain node" $stubPath
Assert "parameterised run into a missing save dir exits 0" ($r.code -eq 0)
Assert "defaults file written" (Test-Path "$fresh/defaults")
Assert-Contains "it says the agent was set" $r.out 'Default agent: opencode'

# -show names where each agent's model was set
$showD = Join-Path $tmp 'show-d'
$null = New-Item -ItemType Directory -Force -Path "$showD/opencode-v2/.config/opencode"
Set-Content -Path "$showD/defaults" -Value "default-agent=opencode`nmodel.opencode=anthropic/claude-sonnet-4-5"
Set-Content -Path "$showD/opencode-v2/.config/opencode/opencode.json" -Value "{`n  `"model`": `"anthropic/claude-sonnet-4-5`"`n}"
$r = Invoke-Scenario "& '$defaults' -saveDir '$showD' -show" $stubPath
Assert-Contains "-show shows the model" $r.out 'model for opencode:'
Assert-Contains "-show shows the model value" $r.out 'anthropic/claude-sonnet-4-5'
Assert-Contains "-show names the model file" $r.out "(set in $showD/opencode-v2/.config/opencode/opencode.json)"

# Switching the default agent interactively explains that the agent's own state,
# and login, come with it
$noteD = Join-Path $tmp 'note-d'
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$noteD'" $stubPath @('opencode', 'none', 'none', 'none', 'none')
Assert "interactive switch exits 0" ($r.code -eq 0)
Assert-Contains "the switch explains each agent's own state and login" $r.out 'log in again'
Assert "the switched agent is saved" ((Get-Content "$noteD/defaults") -contains 'default-agent=opencode')

# Plain Code-It says when the saved agent is what it launches
$agentD = Join-Path $tmp 'agent-note'; $null = New-Item -ItemType Directory -Force -Path $agentD
Set-Content -Path "$agentD/defaults" -Value 'default-agent=claude'
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$agentD'" $stubPath
Assert-Contains "Code-It says which saved agent it launches" $r.out 'Using saved default agent: claude'
Remove-Item "$agentD/defaults"
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$agentD'" $stubPath
Assert "no default agent: no agent note" (-not $r.out.Contains('saved default agent'))

# ---------------------------------------------------------------------------
"11. -trustWorkDir saves yes or no; Code-It passes the agent's AGENT_TRUST_ENV"
$trustD = Join-Path $tmp 'trust-d'
$r = Invoke-Scenario "& '$defaults' -saveDir '$trustD' -trustWorkDir yes" $stubPath
Assert "-trustWorkDir yes exits 0" ($r.code -eq 0)
Assert "defaults file records trust-work-dir=yes" ((Get-Content "$trustD/defaults") -contains 'trust-work-dir=yes')
$r = Invoke-Scenario "& '$defaults' -saveDir '$trustD' -show" $stubPath
Assert "-show shows trust work dir" ($r.out -match 'trust work dir:\s+yes')
$r = Invoke-Scenario "& '$defaults' -saveDir '$trustD' -trustWorkDir maybe" $stubPath
Assert "-trustWorkDir maybe fails" ($r.code -ne 0)
Assert "a bad answer keeps what is saved" ((Get-Content "$trustD/defaults") -contains 'trust-work-dir=yes')

$r = Invoke-Scenario "& '$codeIt' -c -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert-Contains "the saved default says so" $r.out 'Using saved default: trust the work dir'
Assert-Contains "the saved default sets claude's trust variable" $r.out '-e CLAUDE_CODE_SANDBOXED=1'
$r = Invoke-Scenario "& '$codeIt' -c -trustWorkDir:`$false -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert "-trustWorkDir:`$false beats the saved default" (-not $r.out.Contains('CLAUDE_CODE_SANDBOXED'))
$r = Invoke-Scenario "& '$codeIt' -o -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert "an agent with no AGENT_TRUST_ENV gets nothing" (-not $r.out.Contains('CLAUDE_CODE_SANDBOXED'))
$r = Invoke-Scenario "& '$codeIt' -noAgent -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert "-noAgent gets nothing" (-not $r.out.Contains('CLAUDE_CODE_SANDBOXED'))

$r = Invoke-Scenario "& '$defaults' -saveDir '$trustD' -trustWorkDir no" $stubPath
Assert "-trustWorkDir no exits 0" ($r.code -eq 0)
Assert "no removes the saved default" (-not ((Get-Content "$trustD/defaults") -match '^trust-work-dir='))
$r = Invoke-Scenario "& '$codeIt' -c -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert "by default claude is not told to trust" (-not $r.out.Contains('CLAUDE_CODE_SANDBOXED'))
$r = Invoke-Scenario "& '$codeIt' -c -trustWorkDir -dryRun -WorkDirToMount '$scriptDir' -saveDir '$trustD'" $stubPath
Assert-Contains "-trustWorkDir sets claude's trust variable" $r.out '-e CLAUDE_CODE_SANDBOXED=1'

# Interactive: the last question; blank keeps, yes saves. Answers: agent,
# antigravity-cli's model, claude's model, opencode's model, toolchain, trust
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$trustD'" $stubPath @('', '', '', '', '', 'yes')
Assert "interactive yes saves trust-work-dir" ((Get-Content "$trustD/defaults") -contains 'trust-work-dir=yes')
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$trustD'" $stubPath @('', '', '', '', '', '')
Assert "interactive blank keeps trust-work-dir" ((Get-Content "$trustD/defaults") -contains 'trust-work-dir=yes')

# ---------------------------------------------------------------------------
"12. -runtime saves the default container runtime; -show shows it; the last question"
$stubWslcD = Join-Path $tmp 'stub-wslc'
$null = New-Item -ItemType Directory -Force -Path $stubWslcD
if ($env:OS -eq 'Windows_NT') {
    Set-Content -Path (Join-Path $stubWslcD 'wslc.cmd') -Value "@echo off`r`necho stub wslc: %*"
} else {
    Set-Content -Path (Join-Path $stubWslcD 'wslc') -Value "#!/bin/sh`necho `"stub wslc: `$*`""
    chmod +x (Join-Path $stubWslcD 'wslc')
}
$wslcPathD = "$stubWslcD$sep$stubPath"
$rtD = Join-Path $tmp 'rt-d'
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -runtime wslc" $wslcPathD
Assert "-runtime wslc exits 0" ($r.code -eq 0)
Assert "-runtime wslc saves default-runtime" ((Get-Content "$rtD/defaults") -contains 'default-runtime=wslc')
Assert "an installed runtime saves without a warning" (-not $r.out.Contains('not found'))
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -show" $stubPath
Assert "-show shows the default runtime" ($r.out -match 'default runtime:\s+wslc')
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -r container" $stubPath
Assert "off macOS, -r container is refused" ($r.code -ne 0)
Assert-Contains "and says Apple's container is macOS only" $r.out 'runs only on macOS'
Assert "and keeps what is saved" ((Get-Content "$rtD/defaults") -contains 'default-runtime=wslc')
$env:CODE_IT_PLATFORM = 'windows'
try { $r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -r container" $stubPath } finally { $env:CODE_IT_PLATFORM = $null }
Assert-Contains "on Windows, the refusal says to use wslc" $r.out 'use wslc'
# On macOS, where it can run, a container not installed is saved with a warning
$env:CODE_IT_PLATFORM = 'macos'
try { $r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -r container" $stubPath } finally { $env:CODE_IT_PLATFORM = $null }
Assert "-r container exits 0 on macOS though container is not installed" ($r.code -eq 0)
Assert-Contains "a runtime not installed is saved with a warning" $r.out "'container' is not found"
Assert "-r container replaces the saved runtime" ((Get-Content "$rtD/defaults") -contains 'default-runtime=container')
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -runtime podman" $stubPath
Assert "-runtime podman fails" ($r.code -ne 0)
Assert "an unknown runtime keeps what is saved" ((Get-Content "$rtD/defaults") -contains 'default-runtime=container')
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -runtime wslc -dryRun" $stubPath
Assert-Contains "-runtime -dryRun says what it would set" $r.out 'default-runtime=wslc'
Assert "-runtime -dryRun changes nothing" ((Get-Content "$rtD/defaults") -contains 'default-runtime=container')
$r = Invoke-Scenario "& '$defaults' -saveDir '$rtD' -runtime none" $stubPath
Assert "-runtime none clears it" (-not ((Get-Content "$rtD/defaults") -match '^default-runtime='))
$r = Invoke-Scenario "& '$defaults' -help" $stubPath
Assert-Contains "-help documents -runtime" $r.out '-runtime'
# Answers: agent, antigravity-cli's model, claude's model, opencode's model,
# toolchain, trust, runtime
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$rtD'" $wslcPathD @('', '', '', '', '', '', 'wslc')
Assert "interactive wslc saves wslc" ((Get-Content "$rtD/defaults") -contains 'default-runtime=wslc')
Assert-Contains "interactive marks the runtimes found" $r.out '* wslc'
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$rtD'" $wslcPathD @('', '', '', '', '', '', '')
Assert "interactive blank keeps the runtime" ((Get-Content "$rtD/defaults") -contains 'default-runtime=wslc')
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$rtD'" $wslcPathD @('', '', '', '', '', '', 'none')
Assert "interactive none clears the runtime" (-not ((Get-Content "$rtD/defaults") -match '^default-runtime='))

# ---------------------------------------------------------------------------
"13. Interactive marks multiple detected agents and toolchains with *"
$stubMulti = Join-Path $tmp 'stub-multi'
$null = New-Item -ItemType Directory -Force -Path $stubMulti
foreach ($tool in @('claude', 'opencode', 'node', 'bun')) {
    if ($env:OS -eq 'Windows_NT') {
        Set-Content -Path (Join-Path $stubMulti "$tool.cmd") -Value "@echo off`r`necho 1.0.0"
    } else {
        $p = Join-Path $stubMulti $tool
        Set-Content -Path $p -Value "#!/bin/sh`necho 1.0.0"
        chmod +x $p
    }
}
$multiD = Join-Path $tmp 'multi-d'
$r = Invoke-ScenarioWithAnswers "& '$defaults' -saveDir '$multiD'" "$stubMulti$sep$stubPath" @('', '', '', '', '', '', '')
Assert "multiple detected agents: claude marked *" ($r.out -match '\d+\) claude \*')
Assert "multiple detected agents: opencode marked *" ($r.out -match '\d+\) opencode \*')
Assert "multiple detected toolchains: node marked *" ($r.out -match '\d+\) node \*')
Assert "multiple detected toolchains: bun marked *" ($r.out -match '\d+\) bun \*')

# ---------------------------------------------------------------------------
"14. Saved default toolchain is not overwritten by image label inspection"
$dtSave = Join-Path $tmp 'dt-keep'
$null = New-Item -ItemType Directory -Force -Path $dtSave
Set-Content -Path (Join-Path $dtSave 'defaults') -Value 'default-toolchain=node'
$dtStub = Join-Path $tmp 'dt-stub'
$null = New-Item -ItemType Directory -Force -Path $dtStub
if ($env:OS -eq 'Windows_NT') {
    Set-Content -Path (Join-Path $dtStub 'docker.cmd') -Value "@echo off`r`nif `"%~1`"==`"images`" echo code-it-alpine-node:latest& goto :eof`r`nif `"%~1`"==`"image`" echo dotnet& goto :eof"
} else {
    $dp = Join-Path $dtStub 'docker'
    Set-Content -Path $dp -Value "#!/bin/sh`ncase `"`$1`" in images) echo code-it-alpine-node:latest;; image) echo dotnet;; esac"
    chmod +x $dp
}
$r = Invoke-Scenario "& '$codeIt' -dryRun -WorkDirToMount '$scriptDir' -saveDir '$dtSave'" "$dtStub$sep$origPath"
Assert-Contains "saved default toolchain stays node and warns on label mismatch" $r.out "looks built for toolchains 'dotnet' but -toolchain is 'node'"
$r = Invoke-Scenario "& '$defaults' -saveDir '$dtSave' -toolchain none" $stubPath
Assert "-toolchain none exits 0" ($r.code -eq 0)
Assert "-toolchain none clears default-toolchain" (-not ((Get-Content "$dtSave/defaults") -match '^default-toolchain='))

# ---------------------------------------------------------------------------
""
"Results: $script:pass passed, $script:fail failed"
if ($script:fail -gt 0) { exit 1 }
