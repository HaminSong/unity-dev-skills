<#
.SYNOPSIS
  Lays down the standard folder tree, layer asmdefs, starter code, docs and rules
  into an existing Unity project. Never overwrites existing files and never writes .meta files.
  With -DocsOnly it writes only the docs and rule files, for a project that already has its own code.

.PARAMETER ProjectPath
  Root of an existing Unity project (must contain ProjectSettings/ProjectVersion.txt).
.PARAMETER Prefix
  PascalCase prefix for assembly names and root namespaces (Game -> Game.Core, Game.Gameplay, ...).
.PARAMETER Product
  Product name for Player Settings. Omit to keep the project's current name (Apply Defaults then leaves it alone).
.PARAMETER Company
  Company name for Player Settings. Omit to keep the project's current name.
.PARAMETER Skip
  Optional layers to leave out: Data, UI, Persistence (comma-separated or array).
.PARAMETER Urp
  true/false to force URP references on or off. Omit to auto-detect from Packages/manifest.json.
.PARAMETER FastPlayMode
  Opt in to fast Enter Play Mode: Apply Defaults turns Domain Reload off. Omit to keep Unity's default (reload on every Play).
.PARAMETER DocsOnly
  For a project that already has code: write only the docs, rule files and git files. No folders, no asmdefs, no starter code.
  The docs are marked as adopted, so their rules do not override what the existing code does.
.PARAMETER CompositionRoot
  With -DocsOnly: the class name of the project's existing composition root, used in the docs instead of GameBootstrapper.
.PARAMETER StableBranch
  Name of the release branch the docs refer to. Omit to detect it from the repository (origin's default branch, else main or master); main when there is no repository.
.PARAMETER Lfs
  auto (default), on or off. auto leaves the Git LFS entries out of .gitattributes when the repository already has binaries committed without LFS.
.PARAMETER NamingRules
  auto (default), on or off. Whether .editorconfig carries the naming rules. auto: on, except with -DocsOnly, where existing code may follow another convention.
.PARAMETER DryRun
  Print what would be created without writing anything.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scaffold.ps1 -ProjectPath C:\Dev\MyGame -Prefix Game -Product "My Game" -DryRun
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scaffold.ps1 -ProjectPath C:\Dev\OldGame -DocsOnly -CompositionRoot GameRoot -DryRun
#>
param(
    [Parameter(Mandatory = $true)][string]$ProjectPath,
    [string]$Prefix = "Game",
    [string]$Product = "",
    [string]$Company = "",
    [string[]]$Skip = @(),
    [object]$Urp = $null,
    [switch]$FastPlayMode,
    [switch]$DocsOnly,
    [string]$CompositionRoot = "",
    [string]$StableBranch = "",
    [string]$Lfs = "auto",
    [string]$NamingRules = "auto",
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$skillRoot = Split-Path -Parent $PSScriptRoot
$templates = Join-Path $skillRoot "templates"

# ---------- validate ----------
$ProjectPath = (Resolve-Path -LiteralPath $ProjectPath).Path.TrimEnd('\', '/') # a trailing separator would cut the first letter off every reported path
if (-not (Test-Path -LiteralPath (Join-Path $ProjectPath "ProjectSettings/ProjectVersion.txt"))) {
    throw "Not a Unity project (ProjectSettings/ProjectVersion.txt missing): $ProjectPath"
}
if ($Prefix -cnotmatch '^[A-Z][A-Za-z0-9]*$') { throw "Prefix must be PascalCase letters/digits: $Prefix" }
foreach ($v in @($Product, $Company)) {
    if ($v -match '["\\]') { throw "Product/Company cannot contain a double quote or backslash (they go into a C# string): $v" }
}
if ($CompositionRoot) {
    if (-not $DocsOnly) { throw "-CompositionRoot applies only with -DocsOnly (a new project gets GameBootstrapper)." }
    if ($CompositionRoot -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { throw "CompositionRoot must be a C# class name: $CompositionRoot" }
}
if ($StableBranch -and $StableBranch -notmatch '^[A-Za-z0-9._/-]+$') { throw "StableBranch is not a valid branch name: $StableBranch" }
$Lfs = $Lfs.Trim().ToLowerInvariant()
$NamingRules = $NamingRules.Trim().ToLowerInvariant()
foreach ($pair in @(@("Lfs", $Lfs), @("NamingRules", $NamingRules))) {
    if (@("auto", "on", "off") -notcontains $pair[1]) { throw "-$($pair[0]) must be auto, on or off: $($pair[1])" }
}

$Skip = @($Skip | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$skippable = @("Data", "UI", "Persistence")
foreach ($s in $Skip) {
    if ($skippable -notcontains $s) { throw "Cannot skip layer '$s'. Skippable: $($skippable -join ', ')" }
}

# ---------- packages ----------
$manifestPath = Join-Path $ProjectPath "Packages/manifest.json"
$manifest = if (Test-Path -LiteralPath $manifestPath) { [IO.File]::ReadAllText($manifestPath) } else { "" }
function Has-Package([string]$name) { return $manifest -match ('"' + [regex]::Escape($name) + '"') }

$hasInput = Has-Package "com.unity.inputsystem"
$hasUgui = Has-Package "com.unity.ugui"
$hasTests = Has-Package "com.unity.test-framework"
# -Urp arrives as a string when called through "powershell -File", so parse it instead of casting.
if ($null -eq $Urp -or "$Urp" -eq "") { $useUrp = Has-Package "com.unity.render-pipelines.universal" }
else { $useUrp = -not (@("false", "0", "no", "off", '$false') -contains "$Urp".Trim().ToLowerInvariant()) }

$warnings = New-Object System.Collections.Generic.List[string]
if (-not $hasTests -and -not $DocsOnly) { $warnings.Add("com.unity.test-framework not in manifest: install Test Framework or the Core.Tests assembly will not compile.") }

$urpRefs = if ($useUrp) { @("Unity.RenderPipelines.Core.Runtime", "Unity.RenderPipelines.Universal.Runtime") } else { @() }
$inputRefs = if ($hasInput) { @("Unity.InputSystem") } else { @() }
$uiRefs = if ($hasUgui) { @("UnityEngine.UI", "Unity.TextMeshPro") } else { @() }
$tmpRefs = if ($hasUgui) { @("Unity.TextMeshPro") } else { @() }

# ---------- layer table (see templates/docs/architecture-design.md section 2) ----------
$layers = [ordered]@{
    "Core"        = @{ Dir = "Core"; Refs = @(); NoEngine = $true }
    "Data"        = @{ Dir = "Data"; Refs = @("Core") }
    "Gameplay"    = @{ Dir = "Gameplay"; Refs = @("Core", "Data") + $inputRefs + $tmpRefs + $urpRefs }
    "UI"          = @{ Dir = "UI"; Refs = @("Core") + $uiRefs + $inputRefs + $urpRefs }
    "Persistence" = @{ Dir = "Persistence"; Refs = @("Core") }
    "Bootstrap"   = @{ Dir = "Bootstrap"; Refs = @("Core", "Data", "Gameplay", "UI", "Persistence") }
    "Editor"      = @{ Dir = "Editor"; Refs = @("Core", "Data", "Gameplay", "UI", "Persistence", "Bootstrap") + $uiRefs + $urpRefs; EditorOnly = $true }
    "Core.Tests"  = @{ Dir = "Core/Tests/EditMode"; Refs = @("UnityEngine.TestRunner", "UnityEditor.TestRunner", "Core"); EditorOnly = $true; Test = $true }
}
$ourLayers = @($layers.Keys)
$assets = Join-Path $ProjectPath "Assets"
$scripts = Join-Path $assets "Scripts"
$codeTemplates = Join-Path $templates "code"

# Refuse to scaffold into layer folders that hold code this template did not write: a new asmdef would capture those scripts,
# and starter code dropped next to them can collide with what is already there. A matching asmdef name is not proof of a re-run;
# only the template's own files are. Such a project takes the -DocsOnly path instead.
if (-not $DocsOnly) {
    $ours = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $layers.Keys) { [void]$ours.Add("$($layers[$name].Dir)/$Prefix.$name.asmdef") }
    Get-ChildItem -LiteralPath $codeTemplates -Recurse -File | ForEach-Object {
        [void]$ours.Add($_.FullName.Substring($codeTemplates.Length + 1).Replace('\', '/'))
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $occupied = @()
    foreach ($name in $layers.Keys) {
        if ($Skip -contains $name) { continue }
        $dir = Join-Path $scripts $layers[$name].Dir
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $foreign = 0
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Recurse -File -Include *.cs, *.asmdef, *.asmref -ErrorAction SilentlyContinue)) {
            $rel = $file.FullName.Substring($scripts.Length + 1).Replace('\', '/')
            if ($ours.Contains($rel) -or -not $seen.Add($rel)) { continue }
            $foreign++
        }
        if ($foreign -gt 0) { $occupied += "Assets/Scripts/$($layers[$name].Dir) ($foreign script/assembly file(s) not from this template)" }
    }
    if ($occupied.Count -gt 0) {
        throw ("Layer folder(s) already contain code; a new asmdef would capture it and starter code may collide with it:`n  " + ($occupied -join "`n  ") +
            "`nNothing was written. For a project that already has code, re-run with -DocsOnly (docs and rule files only: no asmdefs, no starter code)" +
            " and follow 'Adopting in an existing project' in references/setup-decisions.md.")
    }
}

# ---------- git (read-only: only to decide what the generated files should say) ----------
$hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
function Invoke-Git([string[]]$gitArgs) {
    if (-not $hasGit) { return @{ Ok = $false; Lines = @() } }
    $ErrorActionPreference = "Continue" # Windows PowerShell 5.1 turns native stderr into a terminating error under "Stop"
    $out = & git -C $ProjectPath -c core.quotepath=off @gitArgs 2>$null
    return @{ Ok = ($LASTEXITCODE -eq 0); Lines = @($out | Where-Object { $_ }) }
}
$inRepo = (Invoke-Git @("rev-parse", "--is-inside-work-tree")).Ok

function Get-StableBranch {
    if ($StableBranch) { return $StableBranch }
    if (-not $inRepo) { return "main" }
    $head = Invoke-Git @("symbolic-ref", "--short", "refs/remotes/origin/HEAD")
    if ($head.Ok -and $head.Lines.Count -gt 0) {
        $name = $head.Lines[0] -replace '^origin/', ''
        if ($name -ne "develop") { return $name }
    }
    foreach ($candidate in @("main", "master")) {
        if ((Invoke-Git @("show-ref", "--verify", "--quiet", "refs/heads/$candidate")).Ok) { return $candidate }
    }
    return "main"
}
$stable = Get-StableBranch

# Git LFS: adding LFS attributes to a repository whose binaries are already committed as plain files makes every one of them
# show as modified. In that case leave the entries out and say so; routing them through LFS later is a deliberate migration.
$gitattributesTemplate = [IO.File]::ReadAllText((Join-Path $templates "gitattributes"), [Text.Encoding]::UTF8)
$useLfs = $true
$lfsReason = ""
if ($Lfs -eq "off") { $useLfs = $false; $lfsReason = "left out on request (-Lfs off)." }
elseif ($Lfs -eq "auto" -and $inRepo) {
    $extensions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in ($gitattributesTemplate -split "`r?`n")) {
        if ($line -match '^\*(\.\S+)\s+lfs\s*$') { [void]$extensions.Add($matches[1]) }
    }
    $plain = 0
    foreach ($file in (Invoke-Git @("ls-files")).Lines) {
        $dot = $file.LastIndexOf('.')
        if ($dot -ge 0 -and $extensions.Contains($file.Substring($dot))) { $plain++ }
    }
    $inLfs = (Invoke-Git @("lfs", "ls-files", "--name-only")).Lines.Count
    if ($plain -gt $inLfs) {
        $useLfs = $false
        $count = $plain - $inLfs
        $lfsReason = "$count binary file(s) are already committed without LFS in this repository. Routing them through LFS is a history migration (git lfs migrate), not just new attribute lines."
        $warnings.Add("Git LFS entries left out of .gitattributes: $count binary file(s) are already committed without LFS (they would all show as modified). Use -Lfs on to add them anyway.")
    }
}

function Remove-LfsEntries([string]$text, [string]$reason) {
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^\[attr\]lfs\s') { $kept.Add("# Git LFS entries omitted: $reason"); continue }
        if ($line -match '^[^#\s]\S*\s+lfs\s*$') { continue }
        $kept.Add($line)
    }
    # Drop section headers left with nothing under them, and the blank runs they leave behind.
    $out = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $kept.Count; $i++) {
        $line = $kept[$i]
        $previousBlank = ($i -eq 0) -or ($kept[$i - 1].Trim() -eq "")
        $nextBlank = ($i -eq $kept.Count - 1) -or ($kept[$i + 1].Trim() -eq "")
        if ($line -match '^#' -and $line -notmatch '^# Git LFS entries omitted' -and $previousBlank -and $nextBlank) { continue }
        if ($line.Trim() -eq "" -and $out.Count -gt 0 -and $out[$out.Count - 1].Trim() -eq "") { continue }
        $out.Add($line)
    }
    return ($out -join $nl)
}

# .editorconfig naming rules warn on every field that follows another convention, so an existing project gets them only on request.
$useNaming = if ($NamingRules -eq "auto") { -not $DocsOnly } else { $NamingRules -eq "on" }
function Remove-NamingRules([string]$text) {
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^# ---- Naming rules') { break }
        $out.Add($line)
    }
    return (($out -join $nl).TrimEnd() + $nl)
}

# ---------- names used in the docs ----------
# The docs need a name for the game even when Player Settings are left alone (-Product omitted): read the current one.
function Get-ProductDisplay {
    if ($Product) { return $Product }
    $settingsPath = Join-Path $ProjectPath "ProjectSettings/ProjectSettings.asset"
    if (Test-Path -LiteralPath $settingsPath) {
        $text = [IO.File]::ReadAllText($settingsPath)
        if ($text -match '(?m)^\s*productName:[ \t]*(.+?)\s*$') {
            $value = $matches[1]
            if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) {
                $value = $value.Substring(1, $value.Length - 2)
                try { $value = [regex]::Unescape($value) } catch { } # Unity writes non-ASCII names as \uXXXX
            }
            elseif ($value.Length -ge 2 -and $value.StartsWith("'") -and $value.EndsWith("'")) {
                $value = $value.Substring(1, $value.Length - 2).Replace("''", "'")
            }
            if ($value.Trim()) { return $value.Trim() }
        }
    }
    return (Split-Path -Leaf $ProjectPath)
}
$productDisplay = Get-ProductDisplay
$compositionRootText = if (-not $DocsOnly) { '`GameBootstrapper`' } elseif ($CompositionRoot) { '`' + $CompositionRoot + '`' } else { "name it here once identified" }

function Resolve-Ref([string]$r) {
    if ($ourLayers -contains $r) { return "$Prefix.$r" }
    return $r
}

function Json-Array([string[]]$items, [string]$indent) {
    if ($items.Count -eq 0) { return "[]" }
    $inner = ($items | ForEach-Object { "$indent    `"$_`"" }) -join ",`n"
    return "[`n$inner`n$indent]"
}

function Build-Asmdef([string]$name, $def) {
    $refs = @($def.Refs | Where-Object { $Skip -notcontains $_ } | ForEach-Object { Resolve-Ref $_ })
    $include = if ($def.EditorOnly) { @("Editor") } else { @() }
    $isTest = [bool]$def.Test
    $lines = @(
        "{",
        "    `"name`": `"$Prefix.$name`",",
        "    `"rootNamespace`": `"$Prefix.$name`",",
        "    `"references`": $(Json-Array $refs '    '),",
        "    `"includePlatforms`": $(Json-Array $include '    '),",
        "    `"excludePlatforms`": [],",
        "    `"allowUnsafeCode`": false,",
        "    `"overrideReferences`": $($isTest.ToString().ToLowerInvariant()),",
        "    `"precompiledReferences`": $(if ($isTest) { Json-Array @('nunit.framework.dll') '    ' } else { '[]' }),",
        "    `"autoReferenced`": $((-not $isTest).ToString().ToLowerInvariant()),",
        "    `"defineConstraints`": $(if ($isTest) { Json-Array @('UNITY_INCLUDE_TESTS') '    ' } else { '[]' }),",
        "    `"versionDefines`": [],",
        "    `"noEngineReferences`": $(([bool]$def.NoEngine).ToString().ToLowerInvariant())",
        "}"
    )
    return ($lines -join "`n") + "`n"
}

# ---------- output helpers ----------
$created = 0; $skipped = 0
$merges = New-Object System.Collections.Generic.List[string]
function Ensure-Dir([string]$path) {
    if (Test-Path -LiteralPath $path) { return }
    Write-Output ("DIR    " + $path.Substring($ProjectPath.Length + 1))
    if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $path | Out-Null }
}

# An existing file is never changed. When that leaves the setup incomplete (rules nobody points to, ignore lines missing),
# say exactly what is missing so it can be merged by hand instead of being skipped silently.
function Get-MergeNote([string]$rel, [string]$path, [string]$content) {
    $existing = [IO.File]::ReadAllText($path)
    switch ($rel.Replace('\', '/')) {
        "AGENTS.md" { if ($existing -notmatch 'coding-guidelines\.md') { return "does not point to the new docs (docs/coding-guidelines.md, collaboration.md, workflow.md)" } }
        "CLAUDE.md" { if ($existing -notmatch 'AGENTS\.md') { return "does not import AGENTS.md" } }
        "docs/README.md" { if ($existing -notmatch 'coding-guidelines\.md') { return "does not list the new documents" } }
        ".gitattributes" { if ($existing -notmatch 'unityyamlmerge') { return "has no Unity smart-merge entries; the template was not merged in" } }
        ".gitignore" {
            $have = New-Object 'System.Collections.Generic.HashSet[string]'
            foreach ($line in ($existing -split "`r?`n")) { [void]$have.Add($line.Trim()) }
            $missing = @($content -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") -and -not $have.Contains($_) })
            if ($missing.Count -gt 0) {
                $shown = @($missing | Select-Object -First 6) -join "  "
                $more = if ($missing.Count -gt 6) { "  (+$($missing.Count - 6) more)" } else { "" }
                return "$($missing.Count) template line(s) missing: $shown$more"
            }
        }
    }
    return ""
}

function Write-NewFile([string]$path, [string]$content) {
    $rel = $path.Substring($ProjectPath.Length + 1)
    if (Test-Path -LiteralPath $path) {
        Write-Output "SKIP   $rel (exists)"
        $script:skipped++
        $note = Get-MergeNote $rel $path $content
        if ($note) {
            Write-Output "MERGE  $rel $note"
            $script:merges.Add("$rel - $note")
        }
        return
    }
    Write-Output "WRITE  $rel"
    $script:created++
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
        [IO.File]::WriteAllText($path, $content, $utf8NoBom)
    }
}

$today = Get-Date -Format "yyyy-MM-dd"
function Fill([string]$text) {
    $text = $text.Replace("{{PREFIX}}", $Prefix).Replace("{{PRODUCT_DISPLAY}}", $productDisplay).Replace("{{PRODUCT}}", $Product).Replace("{{COMPANY}}", $Company)
    $text = $text.Replace("{{DATE}}", $today).Replace("{{STABLE_BRANCH}}", $stable).Replace("{{COMPOSITION_ROOT}}", $compositionRootText)
    return $text.Replace("{{DISABLE_DOMAIN_RELOAD}}", $(if ($FastPlayMode) { "true" } else { "false" }))
}

# Template lines ending in {{NEW}} belong to a freshly scaffolded project, lines ending in {{ADOPT}} to -DocsOnly.
# The other mode's lines are dropped; the marker itself never reaches the output.
function Select-Mode([string]$text) {
    if ($text -notmatch '\{\{(NEW|ADOPT)\}\}') { return $text }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $keep = if ($DocsOnly) { "ADOPT" } else { "NEW" }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^(.*?)\s*\{\{(NEW|ADOPT)\}\}\s*$') {
            if ($matches[2] -eq $keep) { $out.Add($matches[1]) }
            continue
        }
        $out.Add($line)
    }
    return ($out -join $nl)
}

# Remove table rows / mermaid lines that mention a skipped layer (docs only).
$mermaidIds = @{ "Data" = "DATA"; "UI" = "UI"; "Persistence" = "PERS" }
function Strip-Skipped([string]$text) {
    if ($Skip.Count -eq 0) { return $text }
    $out = New-Object System.Collections.Generic.List[string]
    $inMermaid = $false
    foreach ($line in ($text -split "`n")) {
        if ($line -match '^```mermaid') { $inMermaid = $true }
        elseif ($inMermaid -and $line -match '^```') { $inMermaid = $false }
        $drop = $false
        foreach ($s in $Skip) {
            if ($line -match ('^\|\s*`' + [regex]::Escape("$Prefix.$s") + '`')) { $drop = $true }
            if ($inMermaid -and $line -match ('\b' + $mermaidIds[$s] + '\b')) { $drop = $true }
        }
        if (-not $drop) { $out.Add($line) }
    }
    return ($out -join "`n")
}

function Render([string]$text, [bool]$isDocs) {
    $text = Select-Mode (Fill $text)
    if ($isDocs) { $text = Strip-Skipped $text }
    return $text
}

if ($DryRun) { Write-Output "[dry run] nothing is written" }
Write-Output "Project : $ProjectPath"
$productLabel = if ($Product) { $Product } else { "(keep current: $productDisplay)" }
$companyLabel = if ($Company) { $Company } else { "(keep current)" }
Write-Output "Mode    : $(if ($DocsOnly) { 'docs only (existing project: no folders, asmdefs or starter code)' } else { 'full scaffold' })"
Write-Output "Prefix  : $Prefix   Product: $productLabel   Company: $companyLabel"
Write-Output "URP     : $useUrp   Skip: $(if ($Skip.Count) { $Skip -join ', ' } else { '(none)' })   Fast Play Mode: $([bool]$FastPlayMode)"
Write-Output "Git     : stable branch '$stable'   LFS entries: $(if ($useLfs) { 'yes' } else { 'no' })   Naming rules in .editorconfig: $(if ($useNaming) { 'yes' } else { 'no' })"
Write-Output ""

if (-not $DocsOnly) {
    # ---------- 1. asset folders ----------
    foreach ($d in @("Art", "Audio", "Data", "Materials", "Prefabs", "Scenes", "Settings", "Shaders", "ThirdParty")) {
        Ensure-Dir (Join-Path $assets $d)
    }

    # ---------- 2. asmdefs ----------
    foreach ($name in $layers.Keys) {
        if ($Skip -contains $name) { continue }
        $def = $layers[$name]
        $dir = Join-Path $scripts $def.Dir
        Ensure-Dir $dir
        Write-NewFile (Join-Path $dir "$Prefix.$name.asmdef") (Build-Asmdef $name $def)
    }
}

# ---------- 3. template files ----------
$map = @(
    @{ Src = "gitattributes"; Dst = ".gitattributes" },
    @{ Src = "gitignore"; Dst = ".gitignore" },
    @{ Src = "editorconfig"; Dst = ".editorconfig" },
    @{ Src = "AGENTS.md"; Dst = "AGENTS.md" },
    @{ Src = "CLAUDE.md"; Dst = "CLAUDE.md" }
)
foreach ($m in $map) {
    $text = Render ([IO.File]::ReadAllText((Join-Path $templates $m.Src), [Text.Encoding]::UTF8)) $false
    if ($m.Src -eq "gitattributes" -and -not $useLfs) { $text = Remove-LfsEntries $text $lfsReason }
    if ($m.Src -eq "editorconfig" -and -not $useNaming) { $text = Remove-NamingRules $text }
    Write-NewFile (Join-Path $ProjectPath $m.Dst) $text
}

function Copy-Tree([string]$srcRoot, [string]$dstRoot, [bool]$isDocs) {
    Get-ChildItem -LiteralPath $srcRoot -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($srcRoot.Length + 1)
        $text = Render ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) $isDocs
        Write-NewFile (Join-Path $dstRoot $rel) $text
    }
}
Copy-Tree (Join-Path $templates "docs") (Join-Path $ProjectPath "docs") $true
if (-not $DocsOnly) { Copy-Tree $codeTemplates $scripts $false }
Copy-Tree (Join-Path $templates "claude") (Join-Path $ProjectPath ".claude") $false

# ---------- summary ----------
Write-Output ""
Write-Output "Done: $created file(s) $(if ($DryRun) { 'would be written' } else { 'written' }), $skipped skipped (already existed)."
foreach ($w in $warnings) { Write-Output "WARN   $w" }
if ($merges.Count -gt 0) {
    Write-Output "Merge by hand (existing files are never changed by this script):"
    foreach ($m in $merges) { Write-Output "  $m" }
}
if ($DocsOnly) {
    Write-Output "Next   : check the adopted rules against the existing code (the 'Adopted' block at the top of docs/coding-guidelines.md), then merge the files listed above."
}
else {
    Write-Output "Next   : let Unity compile, then run Tools > Project Setup > Apply Defaults and the EditMode tests."
}
