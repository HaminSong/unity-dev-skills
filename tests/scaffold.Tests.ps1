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
    foreach ($item in @(Get-ChildItem -LiteralPath (Join-Path $a "Assets") -Recurse)) { Set-Content -LiteralPath ($item.FullName + ".meta") "guid: 0" }
    Set-Content -LiteralPath (Join-Path $a "Assets/Scripts/UI/icon.png") "not code"
    $r = Invoke-Scaffold @("-ProjectPath", $a, "-Prefix", "Orbit")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "0 file\(s\) written, 27 skipped") "re-run skips all 27 files, with .meta files and an image in the layer folders"
    foreach ($item in @(Get-ChildItem -LiteralPath (Join-Path $a "Assets") -Recurse -File -Filter *.meta)) { Remove-Item -LiteralPath $item.FullName -Force }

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
    Check ($design -match '\| Core, Data, Gameplay \|' -and $design -notmatch 'Gameplay, UI') "skipped layers removed from the References cells of the rows that stay"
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
    Check ((Read-Text $a ".gitattributes") -match '(?m)^\*\.png\s+filter=lfs diff=lfs merge=lfs -text\r?$') "no repository: LFS entries kept"
    Check ((Read-Text $a ".gitattributes") -notmatch '(?m)^\[attr\]') "git attributes are written out on each pattern, without macros"

    # 10. Without -Product the docs still name the game (ProjectSettings first, folder name as a fallback)
    Check ((Read-Text $b "docs/README.md") -match '(?m)^B \S') "docs index falls back to the folder name"
    Check ((Read-Text $b "docs/ARCHITECTURE_MAP.md") -match '(?m)^# B \S') "architecture map title falls back to the folder name"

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
    Check ($guideF -match 'Adopted into an existing project' -and $guideF -match 'not followed: the template''s `IEventBus` was not added' -and $guideF -match 'does not enforce these in this project') "-DocsOnly marks the coding rules as adopted, not in force"
    Check ((Read-Text $f "docs/architecture-design.md") -match 'Adopted into an existing project') "-DocsOnly marks the design doc as a target"
    $mapF = Read-Text $f "docs/ARCHITECTURE_MAP.md"
    Check ($mapF -match '(?m)^# Village Prototype ' -and $mapF -notmatch 'IEventBus' -and $mapF -match '`VillageBootstrap`') "-DocsOnly map: product from ProjectSettings, no starter code listed, given composition root"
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
    Check ($r.Output -match "WARN.*LFS" -and $attrG -notmatch 'filter=lfs') "binaries committed without LFS: LFS entries left out, with a warning"
    Check ($attrG -match 'Git LFS entries omitted: 1 binary' -and $attrG -match 'unityyamlmerge' -and $attrG -notmatch '(?m)^# (Audio|Video|Images)\s*$') ".gitattributes keeps smart merge, says why LFS is missing, leaves no empty sections"
    Check ((Read-Text $g "docs/collaboration.md") -match '`master` and `develop`' -and (Read-Text $g ".claude/skills/ship-to-develop/SKILL.md") -match 'Do not touch `master`') "master-only repository: docs and ship skill say master"

    $h = New-FakeProject "H" $full
    New-Item -ItemType Directory -Force (Join-Path $h "Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $h "Assets/logo.png") "not really a png"
    [void](Invoke-GitIn $h @("init", "-q"))
    [void](Invoke-GitIn $h @("add", "Assets/logo.png"))
    [void](Invoke-GitIn $h @("commit", "-q", "-m", "art"))
    $r = Invoke-Scaffold @("-ProjectPath", $h, "-Lfs", "on", "-StableBranch", "trunk")
    Check ((Read-Text $h ".gitattributes") -match '(?m)^\*\.png\s+filter=lfs') "-Lfs on keeps the LFS entries"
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
    # 15. The project's own code outside the layer folders, re-runs on a grown project, and repositories that differ from the template's picture
    $o = New-FakeProject "O" $full
    New-Item -ItemType Directory -Force (Join-Path $o "Assets/_Game"), (Join-Path $o "Assets/TutorialInfo/Scripts") | Out-Null
    foreach ($i in 1..3) { Set-Content -LiteralPath (Join-Path $o "Assets/_Game/Thing$i.cs") "public class Thing$i { private int hp; }" }
    Set-Content -LiteralPath (Join-Path $o "Assets/TutorialInfo/Scripts/Readme.cs") "public class Readme { }"
    $r = Invoke-Scaffold @("-ProjectPath", $o, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Scripts\s+: 3 outside the layer folders \(Assets/_Game: 3\)" -and $r.Output -match "WARN\s+3 script\(s\) already exist outside the layer folders.*-Adopted") "scripts outside the layers are counted (sample folders are not) and -Adopted is suggested"
    $r = Invoke-Scaffold @("-ProjectPath", $o, "-Adopted")
    $guideO = Read-Text $o "docs/coding-guidelines.md"
    Check ($r.ExitCode -eq 0 -and $r.Output -match "27 file\(s\) written" -and (Test-Path -LiteralPath (Join-Path $o "Assets/Scripts/Core/EventBus.cs"))) "-Adopted still writes the full scaffold"
    Check ($guideO -match 'Adopted into an existing project' -and $guideO -match 'was added by the setup, but the existing code does not use it' -and $guideO -notmatch 'IEventBus` was not added') "-Adopted marks the rules as adopted, with the wording for added starter code"
    Check ((Read-Text $o ".editorconfig") -notmatch 'dotnet_naming' -and (Read-Text $o "docs/ARCHITECTURE_MAP.md") -match 'IEventBus') "-Adopted leaves the naming rules out and still lists the starter code"
    $leftoverO = Get-ChildItem -LiteralPath $o -Recurse -File | Select-String -Pattern '\{\{[A-Z_]+\}\}' -List
    Check (@($leftoverO).Count -eq 0) "-Adopted leaves no placeholders or mode markers"

    Set-Content -LiteralPath (Join-Path $o "Assets/Scripts/Gameplay/Player.cs") "namespace Game.Gameplay { public class Player { } }"
    Remove-Item -LiteralPath (Join-Path $o "docs/workflow.md"), (Join-Path $o "Assets/Scripts/Bootstrap/GameBootstrapper.cs")
    $r = Invoke-Scaffold @("-ProjectPath", $o)
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Mode\s+: re-run on a project this skill set up earlier" -and $r.Output -match "1 file\(s\) written") "a project set up earlier and grown since is a re-run, not a refusal"
    Check ((Test-Path -LiteralPath (Join-Path $o "docs/workflow.md")) -and -not (Test-Path -LiteralPath (Join-Path $o "Assets/Scripts/Bootstrap/GameBootstrapper.cs"))) "the re-run restores a missing doc and does not bring back deleted starter code"

    $q = New-FakeProject "Q" $full
    New-Item -ItemType Directory -Force (Join-Path $q "Assets/Scripts/Core") | Out-Null
    Set-Content -LiteralPath (Join-Path $q "Assets/Scripts/Core/Village.Core.asmdef") '{ "name": "Village.Core" }'
    Set-Content -LiteralPath (Join-Path $q "Assets/Scripts/Core/Rules.cs") "namespace Village.Core { public class Rules { } }"
    $r = Invoke-Scaffold @("-ProjectPath", $q, "-DocsOnly")
    Check ($r.Output -match "Prefix\s+: Village \(from Assets/Scripts/Core/Village\.Core\.asmdef\)" -and (Read-Text $q "docs/architecture-design.md") -match '\| `Village\.Core`') "-DocsOnly takes the prefix the project's asmdefs already use"
    $r = Invoke-Scaffold @("-ProjectPath", $q, "-DocsOnly", "-Prefix", "Other", "-DryRun")
    Check ($r.Output -match "(?m)^Prefix\s+: Other ") "an explicit -Prefix is not overridden by detection"

    # Plain binaries inside the project while the same repository keeps LFS files elsewhere: decided by path, not by counts
    $outer = Join-Path $work "Outer"
    New-Item -ItemType Directory -Force (Join-Path $outer "web"), (Join-Path $outer "game/ProjectSettings"), (Join-Path $outer "game/Packages"), (Join-Path $outer "game/Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $outer "game/ProjectSettings/ProjectVersion.txt") "m_EditorVersion: 6000.3.0f1"
    Set-Content -LiteralPath (Join-Path $outer "game/Packages/manifest.json") $full
    Set-Content -LiteralPath (Join-Path $outer "web/.gitattributes") "*.png filter=lfs diff=lfs merge=lfs -text"
    foreach ($i in 1..4) { Set-Content -LiteralPath (Join-Path $outer "web/img$i.png") "lfs $i" }
    foreach ($i in 1..2) { Set-Content -LiteralPath (Join-Path $outer "game/Assets/tex$i.png") "plain $i" }
    [void](Invoke-GitIn $outer @("init", "-q"))
    $lfs = Invoke-GitIn $outer @("lfs", "install", "--local")
    [void](Invoke-GitIn $outer @("add", "."))
    [void](Invoke-GitIn $outer @("commit", "-q", "-m", "mixed"))
    $r = Invoke-Scaffold @("-ProjectPath", (Join-Path $outer "game"), "-DryRun")
    if ($lfs.ExitCode -eq 0) {
        Check ($r.Output -match "LFS entries: no" -and $r.Output -match "WARN.*2 binary file\(s\) are already committed without LFS") "LFS files elsewhere in the repository do not hide plain binaries in the project"
    }
    else { Write-Output "SKIP  git-lfs is not installed: mixed-repository LFS check not run" }
    Check ($r.Output -match "WARN\s+This repository has no develop branch") "a repository without develop is told the docs assume one"
    [void](Invoke-GitIn $outer @("branch", "develop"))
    $r = Invoke-Scaffold @("-ProjectPath", (Join-Path $outer "game"), "-DryRun")
    Check ($r.Output -notmatch "no develop branch") "with a develop branch there is no such warning"
    # 16. Found by an adversarial review of the script; each was reproduced before it was fixed
    # A project's own file under a starter file's name is not the template's file
    $t1 = New-FakeProject "T1" $full
    New-Item -ItemType Directory -Force (Join-Path $t1 "Assets/Scripts/Core") | Out-Null
    Set-Content -LiteralPath (Join-Path $t1 "Assets/Scripts/Core/EventBus.cs") "using UnityEngine; public class EventBus : MonoBehaviour { public static EventBus Instance; }"
    $r = Invoke-Scaffold @("-ProjectPath", $t1)
    Check ($r.ExitCode -ne 0 -and $r.Output -match "already contain code" -and -not (Test-Path -LiteralPath (Join-Path $t1 "Assets/Scripts/Core/Game.Core.asmdef"))) "the project's own EventBus.cs is not mistaken for the template's"
    Set-Content -LiteralPath (Join-Path $t1 "Assets/Scripts/Core/Game.Core.asmdef") '{ "name": "Game.Core" }'
    Set-Content -LiteralPath (Join-Path $t1 "Assets/Scripts/Core/IEventBus.cs") "public interface IEventBus { }"
    $r = Invoke-Scaffold @("-ProjectPath", $t1, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -notmatch "re-run on a project") "same-named files of the project's own do not make it a re-run"

    # git is only read: not even a dry run may change the repository (git-lfs writes to .git/config when it is called)
    $before = (Get-FileHash -LiteralPath (Join-Path $g ".git/config")).Hash
    [void](Invoke-Scaffold @("-ProjectPath", $g, "-DryRun"))
    Check ((Get-FileHash -LiteralPath (Join-Path $g ".git/config")).Hash -eq $before) "the repository's .git/config is untouched"

    # A staged file is not a committed one
    $t2 = New-FakeProject "T2" $full
    New-Item -ItemType Directory -Force (Join-Path $t2 "Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $t2 "notes.txt") "text"
    [void](Invoke-GitIn $t2 @("init", "-q"))
    [void](Invoke-GitIn $t2 @("add", "notes.txt"))
    [void](Invoke-GitIn $t2 @("commit", "-q", "-m", "notes"))
    Set-Content -LiteralPath (Join-Path $t2 "Assets/logo.png") "not really a png"
    [void](Invoke-GitIn $t2 @("add", "Assets/logo.png"))
    $r = Invoke-Scaffold @("-ProjectPath", $t2, "-DryRun")
    Check ($r.Output -match "LFS entries: yes" -and $r.Output -notmatch "WARN.*LFS") "a binary that is staged but not committed does not switch LFS off"

    # A stray word must not become the prefix
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-Skip", "Data", "UI", "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -notmatch "Prefix\s+: UI") "a stray positional argument is an error, not a prefix"
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-Urp", "nope", "-DryRun")
    Check ($r.ExitCode -ne 0) "rejects -Urp nope"

    # Re-runs keep what the first run decided
    $t3 = New-FakeProject "T3" '{"dependencies":{}}'
    [void](Invoke-Scaffold @("-ProjectPath", $t3, "-Prefix", "Orbit", "-Skip", "UI", "-Product", "Orbit Run"))
    $r = Invoke-Scaffold @("-ProjectPath", $t3)
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Prefix\s+: Orbit \(from" -and $r.Output -match "0 file\(s\) written") "a re-run without -Prefix finds the project's prefix"
    Check (-not (Test-Path -LiteralPath (Join-Path $t3 "Assets/Scripts/UI")) -and $r.Output -match "WARN\s+Layer\(s\) UI have no asmdef") "a re-run without the first run's -Skip does not add the skipped layer"
    Check ($r.Output -notmatch "the project's own document") "a re-run without -Product does not mistake the template's docs for the project's own"
    Set-Content -LiteralPath (Join-Path $t3 "Assets/Scripts/Gameplay/Player.cs") "namespace Orbit.Gameplay { public class Player { } }"
    Remove-Item -LiteralPath (Join-Path $t3 "Assets/Scripts/Core/EventBus.cs")
    $r = Invoke-Scaffold @("-ProjectPath", $t3, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Mode\s+: re-run on a project") "a grown project is still a re-run after one starter file was replaced"

    # "Install Test Framework, then run the scaffold again" must hold on a project that has grown in between
    $t4 = New-FakeProject "T4" '{"dependencies":{}}'
    [void](Invoke-Scaffold @("-ProjectPath", $t4))
    Set-Content -LiteralPath (Join-Path $t4 "Assets/Scripts/Gameplay/Player.cs") "namespace Game.Gameplay { public class Player { } }"
    Set-Content -LiteralPath (Join-Path $t4 "Packages/manifest.json") $full
    $r = Invoke-Scaffold @("-ProjectPath", $t4)
    Check ($r.Output -match "Mode\s+: re-run" -and $r.Output -match "2 file\(s\) written" -and (Test-Path -LiteralPath (Join-Path $t4 "Assets/Scripts/Core/Tests/EditMode/EventBusTests.cs"))) "the test assembly is added on a later run even after the project has grown"
    # Not when the project has made a test assembly of that name itself in the meantime, or an .asmref names it: two assemblies with one name
    foreach ($case in @(@("T4b", "Assets/Tests/Own.asmdef", '{ "name": "Game.Core.Tests" }', "an asmdef"), @("T4c", "Packages/com.example.kit/Tests/Kit.asmref", '{ "reference": "Game.Core.Tests" }', "an .asmref"), @("T4d", "Assets/Old~/Own.asmdef", '{ "name": "Game.Core.Tests" }', $null))) {
        $t4x = New-FakeProject $case[0] '{"dependencies":{}}'
        [void](Invoke-Scaffold @("-ProjectPath", $t4x))
        Set-Content -LiteralPath (Join-Path $t4x "Assets/Scripts/Gameplay/Player.cs") "namespace Game.Gameplay { public class Player { } }"
        New-Item -ItemType Directory -Force (Split-Path -Parent (Join-Path $t4x $case[1])) | Out-Null
        Set-Content -LiteralPath (Join-Path $t4x $case[1]) $case[2]
        Set-Content -LiteralPath (Join-Path $t4x "Packages/manifest.json") $full
        $r = Invoke-Scaffold @("-ProjectPath", $t4x)
        $added = Test-Path -LiteralPath (Join-Path $t4x "Assets/Scripts/Core/Tests/EditMode/Game.Core.Tests.asmdef")
        if ($case[3]) {
            Check ($r.ExitCode -eq 0 -and -not $added -and $r.Output -match "WARN.*test assembly was NOT added" -and $r.Output -match [regex]::Escape((Split-Path -Leaf $case[1])) -and $r.Output -notmatch "plus the test assembly") "on a grown project the late test assembly is left out when $($case[3]) elsewhere already uses its name"
        }
        else {
            Check ($r.ExitCode -eq 0 -and $added -and $r.Output -notmatch "NOT added") "an asmdef of that name in a folder Unity does not import does not hold the late test assembly back"
        }
    }

    # Small things that crashed or misled
    New-Item -ItemType Directory -Force (Join-Path $c "Library") | Out-Null
    Set-Content -LiteralPath (Join-Path $c "Library/EditorInstance.json") '{ "process_id" : 99999999999, "version" : "6000.3.0f1" }'
    $r = Invoke-Scaffold @("-ProjectPath", $c, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Editor\s+: not running on this project \(Library/EditorInstance\.json is left over") "an absurd process id in EditorInstance.json does not crash"
    Remove-Item -LiteralPath (Join-Path $c "Library") -Recurse -Force
    Check ($r.Output -match "(?m)^Scripts\s+: none outside the layer folders\r?$") "a new project says there are no scripts outside the layers"

    $t5 = New-FakeProject "T5" $full
    New-Item -ItemType Directory -Force (Join-Path $t5 "Assets/Code/Core") | Out-Null
    Set-Content -LiteralPath (Join-Path $t5 "Assets/Code/Core/Game.Core.asmdef") '{ "name": "Game.Core" }'
    $r = Invoke-Scaffold @("-ProjectPath", $t5)
    Check ($r.ExitCode -ne 0 -and $r.Output -match "ERROR\s+An assembly with a layer's name already exists" -and -not (Test-Path -LiteralPath (Join-Path $t5 "Assets/Scripts"))) "an assembly of the same name elsewhere in Assets is refused"

    $t6 = New-FakeProject "T6" $full
    Set-Content -LiteralPath (Join-Path $t6 ".gitattributes") "*.unity merge=unityyamlmerge"
    Set-Content -LiteralPath (Join-Path $t6 ".gitignore") "Library/`n/*.csproj`n*.sln*`n**/.claude/settings.local.json"
    [void](Invoke-GitIn $t6 @("init", "-q"))
    $r = Invoke-Scaffold @("-ProjectPath", $t6, "-Lfs", "on", "-DryRun")
    Check ($r.Output -match "MERGE\s+\.gitattributes has no Git LFS entries") "-Lfs on with an existing .gitattributes without LFS says so"
    Check ($r.Output -match "(?m)^MERGE\s+\.gitignore does not ignore: Temp/\s+Obj/\s+Logs/\s+UserSettings/\s+\.claude/launch\.json\r?$") "in a repository, git itself decides what .gitignore covers (/*.csproj, *.sln*, **/ forms count)"

    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $deep = Join-Path $work ("L" * (200 - $work.Length))
        New-Item -ItemType Directory -Force (Join-Path $deep "ProjectSettings"), (Join-Path $deep "Packages") | Out-Null
        Set-Content -LiteralPath (Join-Path $deep "ProjectSettings/ProjectVersion.txt") "m_EditorVersion: 6000.3.0f1"
        Set-Content -LiteralPath (Join-Path $deep "Packages/manifest.json") $full
        $r = Invoke-Scaffold @("-ProjectPath", $deep)
        Check ($r.ExitCode -ne 0 -and $r.Output -match "characters long, more than Windows PowerShell 5\.1 can write" -and -not (Test-Path -LiteralPath (Join-Path $deep "Assets"))) "a path too long for Windows PowerShell 5.1 is refused before anything is written"
    }

    # Dates do not follow the user's calendar
    $t7 = New-FakeProject "T7" $full
    $exe = (Get-Process -Id $PID).Path
    $command = "try { [Threading.Thread]::CurrentThread.CurrentCulture = 'th-TH' } catch { }; & '$scaffold' -ProjectPath '$t7'"
    [void](& $exe -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1 | Out-String)
    $year = (Get-Date).ToString("yyyy", [Globalization.CultureInfo]::InvariantCulture)
    Check ((Read-Text $t7 "docs/workflow.md") -match "\*\*Created\*\* $year-") "the Created date is written in the Gregorian calendar whatever the user's culture"
    # 17. Found when fresh agents followed the rewritten SKILL.md
    Check ((Invoke-Scaffold @("-ProjectPath", $c, "-DryRun")).Output -match "(?m)^Git\s+: no repository here ") "the Git line says when there is no repository"
    [void](Invoke-GitIn $m @("checkout", "-q", "--detach"))
    Check ((Invoke-Scaffold @("-ProjectPath", $m, "-DryRun")).Output -match "(?m)^Git\s+: HEAD detached") "the Git line says when HEAD is detached"
    Check ((Invoke-Scaffold @("-ProjectPath", $l, "-DryRun")).Output -match "(?m)^Git\s+: on branch 'master'") "the Git line names the current branch"

    # A doc that was translated or rewritten after setup is still this skill's document on a later run
    $guidePath = Join-Path $f "docs/coding-guidelines.md"
    $firstLine = (Get-Content -LiteralPath $guidePath)[0]
    Check ($firstLine -match '^<!-- Written by the unity-project-setup skill') "generated docs start with a provenance comment"
    Set-Content -LiteralPath $guidePath ($firstLine + "`n# Translated title`n`nrewritten body, coding-guidelines")
    $r = Invoke-Scaffold @("-ProjectPath", $f, "-DocsOnly", "-DryRun")
    Check ($r.Output -match "SKIP\s+docs.coding-guidelines\.md \(exists\)" -and $r.Output -notmatch "coding-guidelines\.md \(exists: the project's own") "a translated doc that kept the provenance comment is not mistaken for the project's own"
    Check ($r.Output -notmatch "check the adopted rules") "a later run does not ask again to check rules that were already written"
    Check ((Read-Text $f2 "AGENTS.md") -match 'had code before these rules were added') "a fresh AGENTS.md on an existing project says the rules are adopted"
    Check ((Read-Text $a "AGENTS.md") -notmatch 'had code before these rules') "a new project's AGENTS.md does not"
    # 18. Found by a review of 0.4.0, each reproduced first
    # An assembly is identified by the "name" inside its asmdef, not by the file's name
    $u1 = New-FakeProject "U1" $full
    New-Item -ItemType Directory -Force (Join-Path $u1 "Assets/Code") | Out-Null
    Set-Content -LiteralPath (Join-Path $u1 "Assets/Code/Alternate.asmdef") '{ "name": "Orbit.Core" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u1, "-Prefix", "Orbit")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "ERROR\s+An assembly with a layer's name already exists" -and $r.Output -match "Alternate\.asmdef \(assembly name 'Orbit\.Core'\)" -and -not (Test-Path -LiteralPath (Join-Path $u1 "Assets/Scripts"))) "an asmdef that declares a layer's assembly name under another file name is refused"
    $r = Invoke-Scaffold @("-ProjectPath", $u1, "-Prefix", "Other", "-DryRun")
    Check ($r.ExitCode -eq 0) "the same asmdef does not block another prefix"
    $u2 = New-FakeProject "U2" $full
    New-Item -ItemType Directory -Force (Join-Path $u2 "Packages/com.example.kit/Runtime") | Out-Null
    Set-Content -LiteralPath (Join-Path $u2 "Packages/com.example.kit/Runtime/Kit.asmdef") '{ "name": "Game.Gameplay" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u2, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "Kit\.asmdef \(assembly name 'Game\.Gameplay'\)") "an embedded package that declares a layer's assembly name is refused"

    # An .asmref hands its folder's scripts to the assembly it names: one that names a layer about to be created is refused
    $u3 = New-FakeProject "U3" $full
    New-Item -ItemType Directory -Force (Join-Path $u3 "Assets/Legacy"), (Join-Path $u3 "Assets/Vendor") | Out-Null
    Set-Content -LiteralPath (Join-Path $u3 "Assets/Legacy/Legacy.asmref") '{ "reference": "Orbit.Core" }'
    Set-Content -LiteralPath (Join-Path $u3 "Assets/Legacy/Old.cs") "public class Old { }"
    Set-Content -LiteralPath (Join-Path $u3 "Assets/Vendor/Kit.asmref") '{ "reference": "GUID:0123456789abcdef0123456789abcdef" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u3, "-Prefix", "Orbit")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "ERROR\s+An assembly reference file" -and $r.Output -match "Legacy\.asmref \(reference 'Orbit\.Core'\)" -and $r.Output -notmatch "Kit\.asmref" -and -not (Test-Path -LiteralPath (Join-Path $u3 "Assets/Scripts")) -and -not (Test-Path -LiteralPath (Join-Path $u3 "docs"))) "an .asmref that names a layer's assembly is refused, with nothing written"
    $r = Invoke-Scaffold @("-ProjectPath", $u3, "-Prefix", "Other", "-DryRun")
    Check ($r.ExitCode -eq 0) "the same .asmref does not block another prefix"
    $u4 = New-FakeProject "U4" $full
    New-Item -ItemType Directory -Force (Join-Path $u4 "Packages/com.example.kit/Runtime") | Out-Null
    Set-Content -LiteralPath (Join-Path $u4 "Packages/com.example.kit/Runtime/Kit.asmref") '{ "reference": "Game.UI" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u4, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "Kit\.asmref \(reference 'Game\.UI'\)") "an embedded package's .asmref that names a layer's assembly is refused"
    # Not on a later run, when the layer's assembly is already there: adding a folder to it is what an .asmref is for
    $u5 = New-FakeProject "U5" $full
    [void](Invoke-Scaffold @("-ProjectPath", $u5))
    New-Item -ItemType Directory -Force (Join-Path $u5 "Assets/Features/Shop") | Out-Null
    Set-Content -LiteralPath (Join-Path $u5 "Assets/Features/Shop/Shop.asmref") '{ "reference": "Game.Gameplay" }'
    Set-Content -LiteralPath (Join-Path $u5 "Assets/Features/Shop/Shop.cs") "namespace Game.Gameplay { public class Shop { } }"
    $r = Invoke-Scaffold @("-ProjectPath", $u5, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -notmatch "ERROR") "an .asmref into a layer assembly that already exists does not block a later run"
    # Not for the test assembly while Test Framework is missing: this run does not create it. Once the package is there, it does
    $u6 = New-FakeProject "U6" '{"dependencies":{}}'
    New-Item -ItemType Directory -Force (Join-Path $u6 "Assets/Checks") | Out-Null
    Set-Content -LiteralPath (Join-Path $u6 "Assets/Checks/Checks.asmref") '{ "reference": "Game.Core.Tests" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u6, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -notmatch "ERROR" -and $r.Output -match "WARN.*test-framework") "without Test Framework an .asmref that names the test assembly does not block the run"
    Set-Content -LiteralPath (Join-Path $u6 "Packages/manifest.json") $full
    $r = Invoke-Scaffold @("-ProjectPath", $u6, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "Checks\.asmref \(reference 'Game\.Core\.Tests'\)") "with Test Framework the same .asmref is refused"
    # Not in a folder Unity does not import (a name that starts with "." or ends with "~")
    $u7 = New-FakeProject "U7" $full
    New-Item -ItemType Directory -Force (Join-Path $u7 "Assets/Old~"), (Join-Path $u7 "Assets/.archive/Code"), (Join-Path $u7 "Packages/com.example.kit/Samples~/Demo") | Out-Null
    Set-Content -LiteralPath (Join-Path $u7 "Assets/Old~/Old.asmref") '{ "reference": "Game.Core" }'
    Set-Content -LiteralPath (Join-Path $u7 "Assets/.archive/Code/Archive.asmref") '{ "reference": "Game.Gameplay" }'
    Set-Content -LiteralPath (Join-Path $u7 "Packages/com.example.kit/Samples~/Demo/Demo.asmref") '{ "reference": "Game.UI" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u7, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -notmatch "ERROR") "an .asmref in a folder Unity does not import does not block the run"
    # The duplicate-name check for asmdefs is narrowed the same two ways
    $u8 = New-FakeProject "U8" $full
    New-Item -ItemType Directory -Force (Join-Path $u8 "Assets/Old~"), (Join-Path $u8 "Assets/.archive/Code"), (Join-Path $u8 "Packages/com.example.kit/Samples~/Demo") | Out-Null
    Set-Content -LiteralPath (Join-Path $u8 "Assets/Old~/Game.Core.asmdef") '{ "name": "Game.Core" }'
    Set-Content -LiteralPath (Join-Path $u8 "Assets/.archive/Code/Archive.asmdef") '{ "name": "Game.Gameplay" }'
    Set-Content -LiteralPath (Join-Path $u8 "Packages/com.example.kit/Samples~/Demo/Demo.asmdef") '{ "name": "Game.UI" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u8, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -notmatch "ERROR") "an asmdef with a layer's assembly name in a folder Unity does not import does not block the run"
    $u9 = New-FakeProject "U9" '{"dependencies":{}}'
    New-Item -ItemType Directory -Force (Join-Path $u9 "Assets/Checks") | Out-Null
    Set-Content -LiteralPath (Join-Path $u9 "Assets/Checks/Checks.asmdef") '{ "name": "Game.Core.Tests" }'
    $r = Invoke-Scaffold @("-ProjectPath", $u9, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -notmatch "ERROR" -and $r.Output -match "WARN.*test-framework") "without Test Framework an asmdef named like the test assembly does not block the run"
    Set-Content -LiteralPath (Join-Path $u9 "Packages/manifest.json") $full
    $r = Invoke-Scaffold @("-ProjectPath", $u9, "-DryRun")
    Check ($r.ExitCode -ne 0 -and $r.Output -match "Checks\.asmdef \(assembly name 'Game\.Core\.Tests'\)") "with Test Framework the same asmdef is refused"

    # A Unity project in a subfolder of the repository: the attributes must take effect there, as git itself reports
    $nestedRepo = Join-Path $work "NestedRepo"
    $nested = Join-Path $nestedRepo "Game"
    New-Item -ItemType Directory -Force (Join-Path $nested "ProjectSettings"), (Join-Path $nested "Packages"), (Join-Path $nested "Assets") | Out-Null
    Set-Content -LiteralPath (Join-Path $nested "ProjectSettings/ProjectVersion.txt") "m_EditorVersion: 6000.3.0f1"
    Set-Content -LiteralPath (Join-Path $nested "Packages/manifest.json") $full
    [void](Invoke-GitIn $nestedRepo @("init", "-q"))
    $r = Invoke-Scaffold @("-ProjectPath", $nested)
    Check ($r.ExitCode -eq 0 -and $r.Output -match "project in the repository subfolder Game") "a project below the top of the repository is reported as such"
    Set-Content -LiteralPath (Join-Path $nested "Assets/image.png") "not really a png"
    Set-Content -LiteralPath (Join-Path $nested "Assets/Main.unity") "%YAML 1.1"
    $attrs = (Invoke-GitIn $nestedRepo @("check-attr", "filter", "merge", "eol", "--", "Game/Assets/image.png", "Game/Assets/Main.unity", "Game/Assets/Scripts/Core/Game.Core.asmdef")).Output
    Check ($attrs -match "image\.png: filter: lfs" -and $attrs -notmatch "not allowed") "in a subfolder project, git routes a PNG through LFS (check-attr), with no rejected macros"
    Check ($attrs -match "Main\.unity: merge: unityyamlmerge" -and $attrs -match "Game\.Core\.asmdef: eol: lf") "in a subfolder project, smart merge and line endings take effect too"
    $rootAttrs = (Invoke-GitIn $l @("check-attr", "filter", "merge", "--", "Assets/image.png", "Assets/Main.unity")).Output
    [void](Invoke-Scaffold @("-ProjectPath", $l))
    $rootAttrs = (Invoke-GitIn $l @("check-attr", "filter", "merge", "--", "Assets/image.png", "Assets/Main.unity")).Output
    Check ($rootAttrs -match "image\.png: filter: lfs" -and $rootAttrs -match "Main\.unity: merge: unityyamlmerge") "at the top of a repository the same file takes effect as well"

    # An existing .gitattributes with macros below the top of the repository does nothing, and that is said
    $nested2 = Join-Path $nestedRepo "Other"
    New-Item -ItemType Directory -Force (Join-Path $nested2 "ProjectSettings"), (Join-Path $nested2 "Packages") | Out-Null
    Set-Content -LiteralPath (Join-Path $nested2 "ProjectSettings/ProjectVersion.txt") "m_EditorVersion: 6000.3.0f1"
    Set-Content -LiteralPath (Join-Path $nested2 "Packages/manifest.json") $full
    Set-Content -LiteralPath (Join-Path $nested2 ".gitattributes") "[attr]lfs filter=lfs diff=lfs merge=lfs -text`n[attr]unity-yaml merge=unityyamlmerge eol=lf`n*.png lfs`n*.unity unity-yaml"
    $r = Invoke-Scaffold @("-ProjectPath", $nested2, "-DryRun")
    Check ($r.Output -match "MERGE\s+\.gitattributes defines \[attr\] macros, which git ignores below the top of the repository") "an existing macro-based .gitattributes in a subfolder project is called out"

    # A later run on a project that was set up earlier and has nothing new in the layer folders: it says so, and says what no longer applies
    $v1 = New-FakeProject "V1" $full
    $r = Invoke-Scaffold @("-ProjectPath", $v1)
    Check ($r.Output -match "(?m)^Mode\s+: full scaffold\r?$" -and $r.Output -match "Next\s+: let Unity compile") "the first run is a full scaffold and ends with the Unity steps"
    $r = Invoke-Scaffold @("-ProjectPath", $v1, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "Mode\s+: re-run on a project this skill set up earlier \(the layer folders hold only the starter code" -and $r.Output -match "Prefix\s+: Game \(from Assets/Scripts/Core/Game\.Core\.asmdef\)") "a second run on a project with only the starter code is reported as a re-run, with the prefix it found"
    Check ($r.Output -match "Next\s+: nothing to compile or apply" -and $r.Output -notmatch "WARN") "a re-run that writes no code asks for no Unity steps and warns about nothing"
    New-Item -ItemType Directory -Force (Join-Path $v1 "Assets/_Game") | Out-Null
    Set-Content -LiteralPath (Join-Path $v1 "Assets/_Game/Thing.cs") "public class Thing { }"
    $r = Invoke-Scaffold @("-ProjectPath", $v1, "-DryRun")
    Check ($r.Output -match "Scripts\s+: 1 outside the layer folders \(Assets/_Game: 1\)" -and $r.Output -notmatch "WARN.*-Adopted") "once the rule docs exist, scripts outside the layers are counted but -Adopted is no longer suggested"
    $r = Invoke-Scaffold @("-ProjectPath", $v1, "-Adopted", "-FastPlayMode", "-Product", "X", "-DryRun")
    Check ($r.Output -match "WARN\s+No effect on the rule docs: -Adopted" -and $r.Output -match "WARN\s+No effect on Apply Defaults: -Product/-Company, -FastPlayMode") "options that cannot change files that already exist are called out"
    [void](Invoke-Scaffold @("-ProjectPath", $v1, "-FastPlayMode", "-Product", "X"))
    Check ((Read-Text $v1 "Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings.cs") -match 's_disableDomainReload = false;' -and (Read-Text $v1 "docs/coding-guidelines.md") -notmatch 'Adopted into an existing project') "and the existing files stay as they were"

    # The test assembly added on a later run is new code: the Unity steps are asked for again
    $v2 = New-FakeProject "V2" '{"dependencies":{}}'
    [void](Invoke-Scaffold @("-ProjectPath", $v2))
    Set-Content -LiteralPath (Join-Path $v2 "Packages/manifest.json") $full
    $r = Invoke-Scaffold @("-ProjectPath", $v2)
    Check ($r.Output -match "2 file\(s\) written" -and $r.Output -match "Mode\s+: re-run on a project" -and $r.Output -match "Next\s+: let Unity compile") "a re-run that adds the test assembly asks for the Unity steps"

    # An Apply Defaults written by an earlier version of this skill still sets game-specific Player Settings: said, and left alone
    $v3 = New-FakeProject "V3" $full
    [void](Invoke-Scaffold @("-ProjectPath", $v3))
    $oldApply = "using UnityEditor;`nnamespace Game.Editor.ProjectSetup`n{`n    public static class ApplyProjectSettings`n    {`n        [MenuItem(`"Tools/Project Setup/Apply Defaults`")]`n        public static void ApplyDefaults()`n        {`n            PlayerSettings.colorSpace = ColorSpace.Linear;`n            PlayerSettings.defaultInterfaceOrientation = UIOrientation.Portrait;`n        }`n    }`n}`n"
    Set-Content -LiteralPath (Join-Path $v3 "Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings.cs") $oldApply -NoNewline
    $r = Invoke-Scaffold @("-ProjectPath", $v3)
    Check ($r.ExitCode -eq 0 -and $r.Output -match "WARN\s+Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings\.cs was written by an earlier version of this skill: its Apply Defaults still sets color space, screen orientation every time") "an Apply Defaults from an earlier version that sets color space and orientation is called out"
    Check ((Read-Text $v3 "Assets/Scripts/Editor/ProjectSetup/ApplyProjectSettings.cs") -eq $oldApply) "and that file is left exactly as it was"

    # Scripts in a folder whose .asmref names a layer assembly that already exists are part of that layer, by name or by GUID
    $v4 = New-FakeProject "V4" $full
    [void](Invoke-Scaffold @("-ProjectPath", $v4))
    New-Item -ItemType Directory -Force (Join-Path $v4 "Assets/Features/Shop/Items"), (Join-Path $v4 "Assets/Features/Hud"), (Join-Path $v4 "Assets/Vendor") | Out-Null
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Features/Shop/Shop.asmref") '{ "reference": "Game.Gameplay" }'
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Features/Shop/Shop.cs") "namespace Game.Gameplay { public class Shop { } }"
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Features/Shop/Items/Item.cs") "namespace Game.Gameplay { public class Item { } }"
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Scripts/UI/Game.UI.asmdef.meta") "fileFormatVersion: 2`nguid: 0123456789abcdef0123456789abcdef`n"
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Features/Hud/Hud.asmref") '{ "reference": "GUID:0123456789ABCDEF0123456789abcdef" }'
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Features/Hud/Hud.cs") "namespace Game.UI { public class Hud { } }"
    $r = Invoke-Scaffold @("-ProjectPath", $v4, "-DryRun")
    Check ($r.ExitCode -eq 0 -and $r.Output -match "(?m)^Scripts\s+: none outside the layer folders\r?$") "scripts in an .asmref folder of an existing layer assembly (by name or by GUID) are not counted as outside the layers"
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Vendor/Kit.asmref") '{ "reference": "GUID:ffffffffffffffffffffffffffffffff" }'
    Set-Content -LiteralPath (Join-Path $v4 "Assets/Vendor/Kit.cs") "public class Kit { }"
    $r = Invoke-Scaffold @("-ProjectPath", $v4, "-DryRun")
    Check ($r.Output -match "Scripts\s+: 1 outside the layer folders \(Assets/Vendor: 1\)") "scripts in an .asmref folder of some other assembly still count as outside"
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
