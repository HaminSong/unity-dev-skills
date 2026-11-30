# Checks scaffold.ps1 against throwaway Unity project skeletons.
# Runs on Windows PowerShell 5.1 and PowerShell 7 (Windows, macOS, Linux):
#   pwsh -File tests/scaffold.Tests.ps1
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$scaffold = Join-Path $repo "plugins/unity-project-setup/skills/unity-project-setup/scripts/scaffold.ps1"
$work = Join-Path ([IO.Path]::GetTempPath()) ("scaffold-test-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
$failures = New-Object System.Collections.Generic.List[string]

function Check([bool]$condition, [string]$message) {
    if ($condition) { Write-Output "PASS  $message" } else { Write-Output "FAIL  $message"; $failures.Add($message) }
}

function New-FakeProject([string]$name, [string]$manifest) {
    $p = Join-Path $work $name
    New-Item -ItemType Directory -Force (Join-Path $p "ProjectSettings"), (Join-Path $p "Packages") | Out-Null
    Set-Content -LiteralPath (Join-Path $p "ProjectSettings/ProjectVersion.txt") "m_EditorVersion: 6000.3.0f1"
    Set-Content -LiteralPath (Join-Path $p "Packages/manifest.json") $manifest
    return $p
}

# Run the scaffold in a child process, as an agent would, and return its output.
function Invoke-Scaffold([string[]]$arguments) {
    $exe = (Get-Process -Id $PID).Path
    $all = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $scaffold) + $arguments
    # Windows PowerShell 5.1 turns native stderr into terminating errors under "Stop"; expected failures write to stderr.
    $ErrorActionPreference = "Continue"
    $out = & $exe @all 2>&1 | Out-String
    return @{ Output = $out; ExitCode = $LASTEXITCODE }
}

# Runs git inside a fake project (identity and line endings pinned so the checks do not depend on the machine's git config).
function Invoke-GitIn([string]$dir, [string[]]$gitArgs) {
    $ErrorActionPreference = "Continue"
    $out = & git -C $dir -c user.name=test -c user.email=test@example.com -c core.autocrlf=false -c init.defaultBranch=master @gitArgs 2>&1 | Out-String
    return @{ Output = $out; ExitCode = $LASTEXITCODE }
}

function Read-Text([string]$root, [string]$rel) { return (Get-Content -Raw -LiteralPath (Join-Path $root $rel)) }

$full = '{"dependencies":{"com.unity.inputsystem":"1.20.1","com.unity.ugui":"2.0.0","com.unity.test-framework":"1.6.0","com.unity.render-pipelines.universal":"17.3.0"}}'

try {
    # 1. Dry run writes nothing
    $a = New-FakeProject "A" $full
    $r = Invoke-Scaffold @("-ProjectPath", $a, "-Prefix", "Orbit", "-DryRun")
    Check ($r.ExitCode -eq 0) "dry run exits 0"
    Check (-not (Test-Path -LiteralPath (Join-Path $a "Assets"))) "dry run writes nothing"

    # 2. Real run creates the expected tree
    $r = Invoke-Scaffold @("-ProjectPath", $a, "-Prefix", "Orbit", "-Product", "Orbit Run")
    Check ($r.ExitCode -eq 0) "real run exits 0"
    Check ($r.Output -match "27 file\(s\) written") "real run writes 27 files"
    foreach ($d in "Art", "Audio", "Data", "Materials", "Prefabs", "Scenes", "Settings", "Shaders", "ThirdParty") {
        Check (Test-Path -LiteralPath (Join-Path $a "Assets/$d")) "folder Assets/$d exists"
    }
    Check (-not (Test-Path -LiteralPath (Join-Path $a "Assets/Resources"))) "no Assets/Resources"
    foreach ($l in @("Core/Orbit.Core", "Data/Orbit.Data", "Gameplay/Orbit.Gameplay", "UI/Orbit.UI", "Persistence/Orbit.Persistence",
                     "Bootstrap/Orbit.Bootstrap", "Editor/Orbit.Editor", "Core/Tests/EditMode/Orbit.Core.Tests")) {
        Check (Test-Path -LiteralPath (Join-Path $a "Assets/Scripts/$l.asmdef")) "asmdef $l.asmdef exists"
    }
    foreach ($f in ".gitattributes", ".gitignore", ".editorconfig", "AGENTS.md", "CLAUDE.md", "docs/README.md", "docs/workflow.md",
                   "docs/tasks/TEMPLATE.md", ".claude/skills/ship-to-develop/SKILL.md") {
        Check (Test-Path -LiteralPath (Join-Path $a $f)) "file $f exists"
    }
    $core = Get-Content -Raw -LiteralPath (Join-Path $a "Assets/Scripts/Core/Orbit.Core.asmdef") | ConvertFrom-Json
    Check ($core.noEngineReferences -eq $true -and @($core.references).Count -eq 0) "Core has noEngineReferences and no references"
    $ui = Get-Content -Raw -LiteralPath (Join-Path $a "Assets/Scripts/UI/Orbit.UI.asmdef") | ConvertFrom-Json
    Check (-not (@($ui.references) -contains "Orbit.Gameplay")) "UI does not reference Gameplay"
    Check (@($ui.references) -contains "Unity.RenderPipelines.Universal.Runtime") "URP detected from manifest"
    $settings = Get-Content -Raw -LiteralPath (Join-Path $a "Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings.cs")
    Check ($settings -match 'ProductName = "Orbit Run"') "product filled in"
    Check ($settings -notmatch 'defaultInterfaceOrientation|activeInputHandler|colorSpace') "Apply Defaults makes no orientation, input or color-space changes"
    Check ($settings -match 's_disableDomainReload = false;') "fast Play Mode off by default"
    $leftover = Get-ChildItem -LiteralPath $a -Recurse -File | Select-String -Pattern '\{\{[A-Z_]+\}\}' -List
    Check (@($leftover).Count -eq 0) "no unfilled placeholders"
    Check (@(Get-ChildItem -LiteralPath $a -Recurse -File -Filter *.meta).Count -eq 0) "no .meta files written"

    # 3. Re-run skips everything, also after Unity has written a .meta beside every file and folder
    #    (Windows PowerShell 5.1 ignores -Include next to -LiteralPath, so a filter by extension is what keeps .meta files from counting as code)
    Get-ChildItem -LiteralPath (Join-Path $a "Assets") -Recurse | ForEach-Object { Set-Content -LiteralPath ($_.FullName + ".meta") "guid: 0" }
    Set-Content -LiteralPath (Join-Path $a "Assets/Scripts/UI/icon.png") "not code"
    $r = Invoke-Scaffold @("-ProjectPath", $a, "-Prefix", "Orbit")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "0 file\(s\) written, 27 skipped") "re-run skips all 27 files, with .meta files and an image in the layer folders"
    Get-ChildItem -LiteralPath (Join-Path $a "Assets") -Recurse -File -Filter *.meta | Remove-Item -Force

    # 4. Skipped layers, URP off, fast Play Mode
    $b = New-FakeProject "B" $full
    $r = Invoke-Scaffold @("-ProjectPath", $b, "-Skip", "Persistence,UI", "-Urp", "false", "-FastPlayMode")
    Check ($r.ExitCode -eq 0) "skip run exits 0"
    Check (-not (Test-Path -LiteralPath (Join-Path $b "Assets/Scripts/UI"))) "UI layer skipped"
    $boot = Get-Content -Raw -LiteralPath (Join-Path $b "Assets/Scripts/Bootstrap/Game.Bootstrap.asmdef") | ConvertFrom-Json
    Check (-not (@($boot.references) -contains "Game.UI") -and -not (@($boot.references) -contains "Game.Persistence")) "skipped layers removed from references"
    $gp = Get-Content -Raw -LiteralPath (Join-Path $b "Assets/Scripts/Gameplay/Game.Gameplay.asmdef") | ConvertFrom-Json
    Check (-not (@($gp.references) -contains "Unity.RenderPipelines.Universal.Runtime")) "URP references off with -Urp false"
    $design = Get-Content -Raw -LiteralPath (Join-Path $b "docs/architecture-design.md")
    Check ($design -notmatch '\| `Game\.UI`' -and $design -cnotmatch '\bPERS\b') "skipped layers removed from docs table and diagram"
    $settingsB = Get-Content -Raw -LiteralPath (Join-Path $b "Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings.cs")
    Check ($settingsB -match 's_disableDomainReload = true;') "-FastPlayMode turns Domain Reload off"
    Check ($settingsB -match 'ProductName = "";' -and $settingsB -match 'CompanyName = "";') "without -Product/-Company the existing names are kept"

    # 5. Missing packages warn
    $c = New-FakeProject "C" '{"dependencies":{}}'
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-DryRun")
    Check ($r.Output -match "WARN.*test-framework") "missing Test Framework warns"
    Check ($r.Output -notmatch "WARN.*inputsystem") "missing Input System is not treated as a problem"
    Check ($r.Output -notmatch "Core\.Tests\.asmdef|EventBusTests\.cs" -and $r.Output -match "WRITE\s+Assets.Scripts.Core.EventBus\.cs" -and $r.Output -match "25 file\(s\)") "without Test Framework the test assembly is left out, the rest is written"
    Set-Content -LiteralPath (Join-Path $c "Packages/packages-lock.json") '{"dependencies":{"com.unity.test-framework":{"version":"1.6.0","depth":1}}}'
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-DryRun")
    Check ($r.Output -notmatch "WARN.*test-framework" -and $r.Output -match "27 file\(s\)") "Test Framework pulled in by another package (packages-lock.json) counts as installed"

    # 6. Invalid input is rejected
    foreach ($bad in @(@("-Prefix", "game"), @("-Prefix", "System"), @("-Prefix", "Editor"), @("-Skip", "Core"), @("-Orientation", "Portrait"))) {
        $r = Invoke-Scaffold (@("-ProjectPath", $c, "-DryRun") + $bad)
        Check ($r.ExitCode -ne 0) "rejects $($bad -join ' ')"
    }
    $r = Invoke-Scaffold @("-ProjectPath", $work, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "Not a Unity project") "rejects a non-Unity folder"

    # 7. A trailing separator on -ProjectPath does not garble the reported paths
    $d = New-FakeProject "D" $full
    $r = Invoke-Scaffold @("-ProjectPath", ($d + [IO.Path]::DirectorySeparatorChar), "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "DIR\s+Assets[\\/]Art") "trailing separator keeps reported paths intact"

    # 8. Existing code in a layer folder stops the scaffold before anything is written
    $e = New-FakeProject "E" $full
    New-Item -ItemType Directory -Force (Join-Path $e "Assets/Scripts/UI") | Out-Null
    Set-Content -LiteralPath (Join-Path $e "Assets/Scripts/UI/OldHud.cs") "public class OldHud { }"
    $r = Invoke-Scaffold @("-ProjectPath", $e)
    Check ($r.ExitCode -ne 0 -and $r.Output -match "already contain code") "refuses a layer folder that already holds code"
    Check (-not (Test-Path -LiteralPath (Join-Path $e "docs")) -and -not (Test-Path -LiteralPath (Join-Path $e "Assets/Scripts/UI/Game.UI.asmdef"))) "nothing written when refused"
    # 9. A new project gets the new-project wording, and never the adoption notes
    Check ((Read-Text $a "docs/coding-guidelines.md") -notmatch 'Adopted into an existing project') "new project: no adoption note in coding-guidelines"
    $mapA = Read-Text $a "docs/ARCHITECTURE_MAP.md"
    Check ($mapA -match 'IEventBus' -and $mapA -match '`GameBootstrapper`\.') "new project: architecture map lists the starter code"
    Check ((Read-Text $a ".editorconfig") -match 'dotnet_naming_rule') "new project: .editorconfig carries the naming rules"
    Check ((Read-Text $a "docs/collaboration.md") -match '`main` and `develop`') "no repository: stable branch defaults to main"
    Check ((Read-Text $a ".gitattributes") -match '(?m)^\*\.png\s+lfs') "no repository: LFS entries kept"

    # 10. Without -Product the docs still name the game (ProjectSettings first, folder name as a fallback)
    Check ((Get-Content -LiteralPath (Join-Path $b "docs/README.md"))[2] -match '^B ') "docs index falls back to the folder name"
    Check ((Get-Content -LiteralPath (Join-Path $b "docs/ARCHITECTURE_MAP.md"))[0] -match '^# B ') "architecture map title falls back to the folder name"

    # 11. A layer asmdef with the same name is not proof of a re-run: code this template did not write still stops the scaffold
    $f = New-FakeProject "F" $full
    New-Item -ItemType Directory -Force (Join-Path $f "Assets/Scripts/Core") | Out-Null
    Set-Content -LiteralPath (Join-Path $f "Assets/Scripts/Core/Game.Core.asmdef") '{ "name": "Game.Core" }'
    Set-Content -LiteralPath (Join-Path $f "Assets/Scripts/Core/Economy.cs") "namespace Game.Core { public static class Economy { } }"
    Set-Content -LiteralPath (Join-Path $f "ProjectSettings/ProjectSettings.asset") "PlayerSettings:`n  productName: Village Prototype`n"
    Set-Content -LiteralPath (Join-Path $f "AGENTS.md") "# house rules"
    Set-Content -LiteralPath (Join-Path $f ".gitignore") "/[Ll]ibrary/"
    $r = Invoke-Scaffold @("-ProjectPath", $f)
    Check ($r.ExitCode -ne 0 -and $r.Output -match "ERROR\s+Layer folder\(s\) already contain code" -and $r.Output -notmatch "CategoryInfo" -and $r.Output -match "-DocsOnly") "existing code beside a same-named asmdef is refused and points to -DocsOnly"
    Check (-not (Test-Path -LiteralPath (Join-Path $f "docs")) -and -not (Test-Path -LiteralPath (Join-Path $f "Assets/Scripts/Core/EventBus.cs"))) "nothing written when refused (same-named asmdef)"

    # 12. -DocsOnly: docs and rule files only, marked as adopted, existing files reported for merging
    $r = Invoke-Scaffold @("-ProjectPath", $f, "-DocsOnly", "-CompositionRoot", "VillageBootstrap")
    Check ($r.ExitCode -eq 0) "-DocsOnly exits 0"
    Check (-not (Test-Path -LiteralPath (Join-Path $f "Assets/Scripts/Core/EventBus.cs")) -and -not (Test-Path -LiteralPath (Join-Path $f "Assets/Scripts/UI")) -and -not (Test-Path -LiteralPath (Join-Path $f "Assets/Art"))) "-DocsOnly writes no starter code, asmdefs or asset folders"
    Check ((Read-Text $f "Assets/Scripts/Core/Game.Core.asmdef").Trim() -eq '{ "name": "Game.Core" }' -and (Read-Text $f "AGENTS.md").Trim() -eq "# house rules") "-DocsOnly leaves existing files unchanged"
    $guideF = Read-Text $f "docs/coding-guidelines.md"
    Check ($guideF -match 'Adopted into an existing project' -and $guideF -match 'not adopted') "-DocsOnly marks the coding rules as adopted, not in force"
    Check ((Read-Text $f "docs/architecture-design.md") -match 'Adopted into an existing project') "-DocsOnly marks the design doc as a target"
    $mapF = Read-Text $f "docs/ARCHITECTURE_MAP.md"
    Check ($mapF -match '^# Village Prototype ' -and $mapF -notmatch 'IEventBus' -and $mapF -match '`VillageBootstrap`') "-DocsOnly map: product from ProjectSettings, no starter code listed, given composition root"
    Check ((Read-Text $f "docs/collaboration.md") -match '`VillageBootstrap`') "-CompositionRoot reaches collaboration.md"
    Check ((Read-Text $f ".editorconfig") -notmatch 'dotnet_naming') "-DocsOnly leaves the naming rules out of .editorconfig"
    $leftoverF = Get-ChildItem -LiteralPath $f -Recurse -File | Select-String -Pattern '\{\{[A-Z_]+\}\}' -List
    Check (@($leftoverF).Count -eq 0) "-DocsOnly leaves no placeholders or mode markers"
    Check ($r.Output -match 'MERGE\s+AGENTS\.md' -and $r.Output -match 'MERGE\s+\.gitignore does not ignore:.*Temp/.*\.claude/settings\.local\.json' -and $r.Output -match 'Merge by hand') "existing AGENTS.md and .gitignore are reported for merging"
    $r = Invoke-Scaffold @("-ProjectPath", $f, "-DocsOnly", "-CompositionRoot", "VillageBootstrap")
    Check ($r.Output -match "0 file\(s\) written") "-DocsOnly re-run writes nothing"

    $f2 = New-FakeProject "F2" $full
    $r = Invoke-Scaffold @("-ProjectPath", $f2, "-DocsOnly", "-NamingRules", "on")
    Check ((Read-Text $f2 ".editorconfig") -match 'dotnet_naming_rule') "-NamingRules on keeps the naming rules with -DocsOnly"
    Check ((Read-Text $f2 "docs/collaboration.md") -match 'name it here once identified') "-DocsOnly without -CompositionRoot asks for the name"
    foreach ($bad in @(@("-CompositionRoot", "GameRoot"), @("-Lfs", "maybe"), @("-DocsOnly", "-CompositionRoot", "not a name"))) {
        $r = Invoke-Scaffold (@("-ProjectPath", $c, "-DryRun") + $bad)
        Check ($r.ExitCode -ne 0) "rejects $($bad -join ' ')"
    }

    # 13. Git: binaries already committed without LFS, and a master-only repository
    $g = New-FakeProject "G" $full
    New-Item -ItemType Directory -Force (Join-Path $g "Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $g "Assets/logo.png") "not really a png"
    [void](Invoke-GitIn $g @("init", "-q"))
    [void](Invoke-GitIn $g @("add", "Assets/logo.png"))
    $commit = Invoke-GitIn $g @("commit", "-q", "-m", "art")
    Check ($commit.ExitCode -eq 0) "test repository with a committed binary was created"
    $r = Invoke-Scaffold @("-ProjectPath", $g)
    $attrG = Read-Text $g ".gitattributes"
    Check ($r.Output -match "WARN.*LFS" -and $attrG -notmatch '(?m)^\S+\s+lfs\s*$' -and $attrG -notmatch '\[attr\]lfs') "binaries committed without LFS: LFS entries left out, with a warning"
    Check ($attrG -match 'Git LFS entries omitted: 1 binary' -and $attrG -match 'unityyamlmerge' -and $attrG -notmatch '(?m)^# (Audio|Video|Images)\s*$') ".gitattributes keeps smart merge, says why LFS is missing, leaves no empty sections"
    Check ((Read-Text $g "docs/collaboration.md") -match '`master` and `develop`' -and (Read-Text $g ".claude/skills/ship-to-develop/SKILL.md") -match 'Do not touch `master`') "master-only repository: docs and ship skill say master"

    $h = New-FakeProject "H" $full
    New-Item -ItemType Directory -Force (Join-Path $h "Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $h "Assets/logo.png") "not really a png"
    [void](Invoke-GitIn $h @("init", "-q"))
    [void](Invoke-GitIn $h @("add", "Assets/logo.png"))
    [void](Invoke-GitIn $h @("commit", "-q", "-m", "art"))
    $r = Invoke-Scaffold @("-ProjectPath", $h, "-Lfs", "on", "-StableBranch", "trunk")
    Check ((Read-Text $h ".gitattributes") -match '(?m)^\*\.png\s+lfs') "-Lfs on keeps the LFS entries"
    Check ((Read-Text $h "docs/collaboration.md") -match '`trunk` and `develop`') "-StableBranch overrides detection"

    $i = New-FakeProject "I" $full
    Set-Content -LiteralPath (Join-Path $i "notes.txt") "text only"
    [void](Invoke-GitIn $i @("-c", "init.defaultBranch=main", "init", "-q"))
    [void](Invoke-GitIn $i @("add", "notes.txt"))
    [void](Invoke-GitIn $i @("commit", "-q", "-m", "notes"))
    $r = Invoke-Scaffold @("-ProjectPath", $i, "-DryRun")
    Check ($r.Output -match "stable branch 'main'" -and $r.Output -match "LFS entries: yes" -and $r.Output -notmatch "WARN.*LFS") "repository without committed binaries keeps LFS and detects main"
    # 14. Contexts that used to go wrong quietly
    $j = New-FakeProject "J" $full
    Set-Content -LiteralPath (Join-Path $j "docs") "a file, not a folder"
    $r = Invoke-Scaffold @("-ProjectPath", $j)
    Check ($r.ExitCode -ne 0 -and $r.Output -match "docs is a file where a folder is expected" -and -not (Test-Path -LiteralPath (Join-Path $j "AGENTS.md")) -and -not (Test-Path -LiteralPath (Join-Path $j "Assets"))) "a file where a folder must go is refused before anything is written"

    $k = New-FakeProject "K" $full
    New-Item -ItemType Directory -Force (Join-Path $k "Assets"), (Join-Path $k "docs"), (Join-Path $k "Library") | Out-Null
    Set-Content -LiteralPath (Join-Path $k "Assets/Game.cs") "public sealed class Game { }"
    Set-Content -LiteralPath (Join-Path $k "Assets/Notes.cs") "// the base class Game objects derive from lives elsewhere`npublic class Notes { }"
    Set-Content -LiteralPath (Join-Path $k "docs/workflow.md") "# How we release"
    Set-Content -LiteralPath (Join-Path $k ".gitignore") "Library/`nTemp/`nobj/`nLogs/`nUserSettings/`n*.csproj`n*.sln"
    Set-Content -LiteralPath (Join-Path $k "Library/EditorInstance.json") '{ "process_id" : 999999, "version" : "6000.3.0f1" }'
    $r = Invoke-Scaffold @("-ProjectPath", $k, "-DryRun")
    Check ($r.Output -match "WARN.*type named 'Game' exists \(Assets.Game\.cs\)") "a type named like the prefix is flagged (and a comment mentioning it is not)"
    Check ($r.Output -match "SKIP\s+docs.workflow\.md \(exists: the project's own document") "a same-named document of the project's own is called out"
    Check ($r.Output -match "(?m)^MERGE\s+\.gitignore does not ignore: \.claude/settings\.local\.json\s+\.claude/launch\.json\r?$") "a hand-written .gitignore is compared by what it ignores, not line by line"
    Check ($r.Output -match "Editor\s+: not running on this project \(Library/EditorInstance\.json is left over") "a stale EditorInstance.json is not reported as an open Editor"
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-DryRun")
    Check ($r.Output -match "(?m)^Editor\s+: not running on this project\r?$") "no EditorInstance.json: Editor reported as not running"
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-DocsOnly", "-FastPlayMode", "-Product", "X", "-DryRun")
    Check ($r.Output -match "WARN\s+No effect with -DocsOnly.*-Product.*-FastPlayMode") "-DocsOnly says which options do nothing"

    $l = New-FakeProject "L" $full
    [void](Invoke-GitIn $l @("init", "-q"))
    $r = Invoke-Scaffold @("-ProjectPath", $l, "-DryRun")
    Check ($r.Output -match "stable branch 'master'") "a repository with no commits yet: the unborn branch is the stable branch"
    $m = New-FakeProject "M" $full
    Set-Content -LiteralPath (Join-Path $m "notes.txt") "text"
    [void](Invoke-GitIn $m @("-c", "init.defaultBranch=trunk", "init", "-q"))
    [void](Invoke-GitIn $m @("add", "notes.txt"))
    [void](Invoke-GitIn $m @("commit", "-q", "-m", "notes"))
    $r = Invoke-Scaffold @("-ProjectPath", $m, "-DryRun")
    Check ($r.Output -match "stable branch 'trunk'") "a single branch with another name is taken as the stable branch"
    [void](Invoke-GitIn $m @("branch", "release"))
    $r = Invoke-Scaffold @("-ProjectPath", $m, "-DryRun")
    Check ($r.Output -match "stable branch 'main'" -and $r.Output -match "WARN\s+Stable branch not detected") "several branches, none of them main or master: says so instead of guessing silently"
    $n = New-FakeProject "N" $full
    Set-Content -LiteralPath (Join-Path $n ".git") "gitdir: /nowhere"
    $r = Invoke-Scaffold @("-ProjectPath", $n, "-DryRun")
    Check ($r.Output -match "WARN\s+This folder has a \.git entry but git could not read it") "an unreadable repository is reported, not treated as no repository"
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ""
if ($failures.Count -gt 0) {
    Write-Output "$($failures.Count) check(s) failed."
    exit 1
}
Write-Output "All checks passed."
exit 0 # the last child run was an expected failure; don't let its exit code leak out
