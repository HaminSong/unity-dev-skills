<#
.SYNOPSIS
  Lays down the standard folder tree, layer asmdefs, starter code, docs and rules
  into an existing Unity project. Never overwrites existing files and never writes .meta files.
  With -DocsOnly it writes only the docs and rule files, for a project that already has its own code.

.PARAMETER ProjectPath
  Root of an existing Unity project (must contain ProjectSettings/ProjectVersion.txt).
.PARAMETER Prefix
  PascalCase prefix for assembly names and root namespaces (Game -> Game.Core, Game.Gameplay, ...).
  When omitted and the project already has Assets/Scripts/Core/<Prefix>.Core.asmdef, that prefix is used.
.PARAMETER Product
  Product name for Player Settings. Omit to keep the project's current name (Apply Defaults then leaves it alone).
.PARAMETER Company
  Company name for Player Settings. Omit to keep the project's current name.
.PARAMETER Skip
  Optional layers to leave out: Data, UI, Persistence (comma-separated).
.PARAMETER Urp
  true/false to force URP references on or off. Omit to auto-detect from the package manifest.
.PARAMETER FastPlayMode
  Opt in to fast Enter Play Mode: Apply Defaults turns Domain Reload off. Omit to keep Unity's default (reload on every Play).
.PARAMETER DocsOnly
  For a project that already has code: write only the docs, rule files and git files. No folders, no asmdefs, no starter code.
  The docs are marked as adopted, so their rules do not override what the existing code does.
.PARAMETER Adopted
  Full scaffold on a project that already has its own scripts outside the layer folders: the rule docs are marked as adopted
  (existing code wins where the two differ) and the naming rules stay out of .editorconfig. Implied by -DocsOnly.
.PARAMETER CompositionRoot
  With -DocsOnly: the class name of the project's existing composition root, used in the docs instead of GameBootstrapper.
.PARAMETER StableBranch
  Name of the release branch the docs refer to. Omit to detect it from the repository (origin's default branch, else main or master); main when there is no repository.
.PARAMETER Lfs
  auto (default), on or off. auto leaves the Git LFS entries out of .gitattributes when the repository already has binaries committed without LFS.
.PARAMETER NamingRules
  auto (default), on or off. Whether .editorconfig carries the naming rules. auto: on, except with -DocsOnly or -Adopted, where existing code may follow another convention.
.PARAMETER DryRun
  Print what would be created without writing anything.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scaffold.ps1 -ProjectPath C:\Dev\MyGame -Prefix Game -Product "My Game" -DryRun
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scaffold.ps1 -ProjectPath C:\Dev\OldGame -DocsOnly -CompositionRoot GameRoot -DryRun
#>
[CmdletBinding(PositionalBinding = $false)] # a stray word (as in "-Skip Data UI") must be an error, not a silent -Prefix
param(
    [Parameter(Mandatory = $true)][string]$ProjectPath,
    [string]$Prefix = "Game",
    [string]$Product = "",
    [string]$Company = "",
    [string[]]$Skip = @(),
    [object]$Urp = $null,
    [switch]$FastPlayMode,
    [switch]$DocsOnly,
    [switch]$Adopted,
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

# A refusal is an answer, not a crash: a plain message on stdout and exit code 1, with nothing written.
function Stop-Scaffold([string]$message) {
    Write-Output "ERROR  $message"
    exit 1
}

# ---------- the skill's own files ----------
# Starter code the scaffold writes (tests aside). Also how a project this skill set up earlier is recognised.
$starterFiles = @("Core/EventBus.cs", "Core/IEventBus.cs", "Core/GameEvents.cs", "Bootstrap/GameBootstrapper.cs", "Editor/ProjectSetup/ApplyProjectSettings.cs")
$requiredTemplates = @("gitattributes", "gitignore", "editorconfig", "AGENTS.md", "CLAUDE.md",
    "docs/README.md", "docs/ARCHITECTURE_MAP.md", "docs/architecture-design.md", "docs/coding-guidelines.md", "docs/collaboration.md",
    "docs/workflow.md", "docs/tasks/TEMPLATE.md", "claude/skills/ship-to-develop/SKILL.md", "code/Core/Tests/EditMode/EventBusTests.cs") +
    @($starterFiles | ForEach-Object { "code/$_" })
$missingTemplates = @($requiredTemplates | Where-Object { -not (Test-Path -LiteralPath (Join-Path $templates $_) -PathType Leaf) })
if ($missingTemplates.Count -gt 0) {
    Stop-Scaffold "The skill's templates are incomplete (missing under templates/: $($missingTemplates -join ', ')). Reinstall the skill. Nothing was written."
}

# ---------- validate ----------
if (-not (Test-Path -LiteralPath $ProjectPath -PathType Container)) { Stop-Scaffold "Project folder not found: $ProjectPath" }
# ProviderPath, not Path: for a UNC or PSDrive location Path carries a provider prefix that .NET file calls reject.
$ProjectPath = (Resolve-Path -LiteralPath $ProjectPath).ProviderPath.TrimEnd('\', '/') # a trailing separator would cut the first letter off every reported path
if (-not (Test-Path -LiteralPath (Join-Path $ProjectPath "ProjectSettings/ProjectVersion.txt"))) {
    Stop-Scaffold "Not a Unity project (ProjectSettings/ProjectVersion.txt missing): $ProjectPath"
}
$assets = Join-Path $ProjectPath "Assets"
$scripts = Join-Path $assets "Scripts"

$prefixNote = ""
if (-not $PSBoundParameters.ContainsKey("Prefix")) {
    # No prefix given: use the one the project's assemblies already carry (an existing project, or a re-run), not the default.
    $coreDir = Join-Path $scripts "Core"
    $coreAsmdefs = @()
    if (Test-Path -LiteralPath $coreDir -PathType Container) {
        $coreAsmdefs = @(Get-ChildItem -LiteralPath $coreDir -File | Where-Object { $_.Name -cmatch '^[A-Z][A-Za-z0-9]*\.Core\.asmdef$' })
    }
    if ($coreAsmdefs.Count -eq 1) {
        $Prefix = $coreAsmdefs[0].Name -replace '\.Core\.asmdef$', ''
        $prefixNote = " (from Assets/Scripts/Core/$($coreAsmdefs[0].Name))"
    }
}
if ($Prefix -cnotmatch '^[A-Z][A-Za-z0-9]*$') { Stop-Scaffold "Prefix must be PascalCase letters/digits: $Prefix" }
# The prefix becomes a root namespace. These would collide with .NET or Unity's own (a namespace called Editor breaks every "class X : Editor").
if (-not $prefixNote -and @("System", "Microsoft", "Mono", "NUnit", "Unity", "UnityEngine", "UnityEditor", "Editor") -contains $Prefix) {
    Stop-Scaffold "Prefix '$Prefix' is a namespace .NET or Unity already uses; pick the game's own name."
}
foreach ($v in @($Product, $Company)) {
    if ($v -match '["\\]') { Stop-Scaffold "Product/Company cannot contain a double quote or backslash (they go into a C# string): $v" }
}
if ($CompositionRoot) {
    if (-not $DocsOnly) { Stop-Scaffold "-CompositionRoot applies only with -DocsOnly (a new project gets GameBootstrapper)." }
    if ($CompositionRoot -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { Stop-Scaffold "CompositionRoot must be a C# class name: $CompositionRoot" }
}
if ($StableBranch -and $StableBranch -notmatch '^[A-Za-z0-9._/-]+$') { Stop-Scaffold "StableBranch is not a valid branch name: $StableBranch" }
$Lfs = $Lfs.Trim().ToLowerInvariant()
$NamingRules = $NamingRules.Trim().ToLowerInvariant()
foreach ($pair in @(@("Lfs", $Lfs), @("NamingRules", $NamingRules))) {
    if (@("auto", "on", "off") -notcontains $pair[1]) { Stop-Scaffold "-$($pair[0]) must be auto, on or off: $($pair[1])" }
}
# -Urp arrives as a string when called through "powershell -File", so parse it instead of casting.
$urpGiven = ($null -ne $Urp -and "$Urp".Trim() -ne "")
$urpText = "$Urp".Trim().ToLowerInvariant().TrimStart('$')
if ($urpGiven -and @("true", "false", "1", "0", "yes", "no", "on", "off") -notcontains $urpText) { Stop-Scaffold "-Urp must be true or false: $Urp" }

$Skip = @($Skip | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$skippable = @("Data", "UI", "Persistence")
foreach ($s in $Skip) {
    if ($skippable -notcontains $s) { Stop-Scaffold "Cannot skip layer '$s'. Skippable: $($skippable -join ', ')" }
}

# ---------- packages ----------
# manifest.json lists what the project asked for; packages-lock.json also lists what those packages pulled in.
$manifest = ""
foreach ($packageFile in @("Packages/manifest.json", "Packages/packages-lock.json")) {
    $packagePath = Join-Path $ProjectPath $packageFile
    if (Test-Path -LiteralPath $packagePath) { $manifest += [IO.File]::ReadAllText($packagePath) }
}
function Has-Package([string]$name) { return $manifest -match ('"' + [regex]::Escape($name) + '"') }

$hasInput = Has-Package "com.unity.inputsystem"
$hasUgui = Has-Package "com.unity.ugui"
$hasTests = Has-Package "com.unity.test-framework"
$useUrp = if ($urpGiven) { @("true", "1", "yes", "on") -contains $urpText } else { Has-Package "com.unity.render-pipelines.universal" }

$warnings = New-Object System.Collections.Generic.List[string]
$writeTests = $hasTests
if ($DocsOnly) {
    $unused = @()
    if ($Product -or $Company) { $unused += "-Product/-Company (Player Settings are not touched; -Product only names the game in the docs)" }
    if ($FastPlayMode) { $unused += "-FastPlayMode" }
    if ($urpGiven) { $unused += "-Urp" }
    if ($unused.Count -gt 0) { $warnings.Add("No effect with -DocsOnly, which writes no settings menu and no asmdefs: $($unused -join '; ').") }
}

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
$codeTemplates = Join-Path $templates "code"
$codeExtensions = @(".cs", ".asmdef", ".asmref")

# ---------- whose code is in the layer folders? ----------
# A file counts as the template's own by what it is, not by where it sits: an asmdef that declares the layer's assembly name,
# a script that declares the namespace the template gives it. A project's own EventBus.cs at the same path is not ours.
function Test-OurAsmdef([string]$layerName) {
    $path = Join-Path $scripts "$($layers[$layerName].Dir)/$Prefix.$layerName.asmdef"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    return [IO.File]::ReadAllText($path) -match ('"name"\s*:\s*"' + [regex]::Escape("$Prefix.$layerName") + '"')
}
$templateNamespaces = @{}
Get-ChildItem -LiteralPath $codeTemplates -Recurse -File | ForEach-Object {
    $text = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8).Replace("{{PREFIX}}", $Prefix)
    if ($text -match '(?m)^\s*namespace\s+([\w.]+)') { $templateNamespaces[$_.FullName.Substring($codeTemplates.Length + 1).Replace('\', '/')] = $matches[1] }
}
function Test-OurCode([string]$rel) {
    if (-not $templateNamespaces.ContainsKey($rel)) { return $false }
    $path = Join-Path $scripts $rel
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    return [IO.File]::ReadAllText($path) -match ('(?m)^\s*namespace\s+' + [regex]::Escape($templateNamespaces[$rel]) + '\b')
}

$writeCode = -not $DocsOnly   # folders, asmdefs and starter code
$setUpEarlier = $false        # this skill's Core assembly and starter code are already in place
$grown = $false               # set up by this skill earlier and developed since
$addTestsOnly = $false        # a grown project that never got its test assembly (Test Framework was missing at first)
if (-not $DocsOnly) {
    # Set up by this skill before: its Core assembly and at least two of its starter files are in place.
    $setUpEarlier = (Test-OurAsmdef "Core") -and (@($starterFiles | Where-Object { Test-OurCode $_ }).Count -ge 2)

    # On such a project an optional layer without an asmdef was left out on purpose (-Skip the first time, or removed since).
    # Writing its asmdef now would add an assembly nothing references.
    if ($setUpEarlier) {
        $leftOut = @($skippable | Where-Object { ($Skip -notcontains $_) -and -not (Test-Path -LiteralPath (Join-Path $scripts "$($layers[$_].Dir)/$Prefix.$_.asmdef")) })
        if ($leftOut.Count -gt 0) {
            $Skip = @($Skip) + $leftOut
            $warnings.Add("Layer(s) $($leftOut -join ', ') have no asmdef in this project, which was set up earlier: treated as left out and not added now. To add one, create its asmdef and add it to the references of Bootstrap and Editor.")
        }
    }

    # Refuse to scaffold into layer folders that hold code this template did not write: a new asmdef would capture those scripts,
    # and starter code dropped next to them can collide with what is already there. A matching asmdef name is not proof of a re-run.
    # (Filtered by extension here, not with -Include: Windows PowerShell 5.1 ignores -Include next to -LiteralPath, which would count
    #  the .meta files Unity writes beside every script as foreign code and refuse every re-run.)
    $asmdefLayer = @{}
    foreach ($name in $layers.Keys) { $asmdefLayer["$($layers[$name].Dir)/$Prefix.$name.asmdef"] = $name }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $occupied = @()
    foreach ($name in $layers.Keys) {
        if ($Skip -contains $name) { continue }
        $dir = Join-Path $scripts $layers[$name].Dir
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $foreign = 0
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue)) {
            if ($codeExtensions -notcontains $file.Extension.ToLowerInvariant()) { continue }
            $rel = $file.FullName.Substring($scripts.Length + 1).Replace('\', '/')
            if (-not $seen.Add($rel)) { continue }
            if ($asmdefLayer.ContainsKey($rel)) { if (Test-OurAsmdef $asmdefLayer[$rel]) { continue } }
            elseif (Test-OurCode $rel) { continue }
            $foreign++
        }
        if ($foreign -gt 0) { $occupied += "Assets/Scripts/$($layers[$name].Dir) ($foreign script/assembly file(s) not from this template)" }
    }
    # Grown since it was set up: a re-run. Missing docs and rule files may still be added, but asmdefs and starter code are not
    # written into a living codebase (a starter file that is missing there was most likely deleted on purpose).
    if ($occupied.Count -gt 0 -and $setUpEarlier) {
        $grown = $true
        $writeCode = $false
        $occupied = @()
        # The one exception: the test assembly that could not be written the first time because Test Framework was missing.
        $testsDir = Join-Path $scripts "Core/Tests"
        $hasTestCode = (Test-Path -LiteralPath $testsDir -PathType Container) -and
            (@(Get-ChildItem -LiteralPath $testsDir -Recurse -File | Where-Object { $codeExtensions -contains $_.Extension.ToLowerInvariant() }).Count -gt 0)
        $addTestsOnly = $hasTests -and -not $hasTestCode -and (Test-OurCode "Core/EventBus.cs")
    }
    if ($occupied.Count -gt 0) {
        Stop-Scaffold ("Layer folder(s) already contain code; a new asmdef would capture it and starter code may collide with it:`n  " + ($occupied -join "`n  ") +
            "`nNothing was written. For a project that already has code, re-run with -DocsOnly (docs and rule files only: no asmdefs, no starter code; add -DryRun to see first what it would write)" +
            " and follow 'Adopting in an existing project' in references/setup-decisions.md.")
    }
}

# Without the Test Framework the test assembly does not compile, and one assembly that does not compile blocks Play Mode and
# every Editor menu, Apply Defaults included. Leave the tests out and say how to add them; a later run writes just those files.
if ($writeCode -and -not $hasTests) {
    $warnings.Add("com.unity.test-framework is not installed: the Core.Tests assembly and EventBusTests were NOT written (they would not compile, which blocks the whole project). Install Test Framework, then run the scaffold again to add them.")
}

# ---------- what else is in Assets ----------
# Scripts outside the layer folders: the scaffold leaves them where they are (they stay in Assembly-CSharp), but the rule docs
# should not claim to describe code they never saw. Counted here so the caller can decide (-Adopted); third-party and sample
# folders are left out of the count.
$rulesAdopted = [bool]($DocsOnly -or $Adopted)
$outsideLine = if ($writeCode) { "none outside the layer folders" } else { "" }
$duplicates = @()
# The assemblies this run can write: not a skipped layer, and not the test assembly while Test Framework is missing.
$ourAssemblies = @($layers.Keys | Where-Object { ($Skip -notcontains $_) -and -not ($layers[$_].Test -and -not $writeTests) } | ForEach-Object { "$Prefix.$_" })
# An assembly reference file (.asmref) hands every script in its folder to the assembly it names. One that names a layer's
# assembly this run is about to create would put scripts the template never saw into that assembly. A layer whose asmdef is
# already in place is left out: adding a folder to an existing assembly is what the file is for.
$captures = @()
$newAssemblies = @($ourAssemblies | Where-Object { $name = $_.Substring($Prefix.Length + 1); -not (Test-Path -LiteralPath (Join-Path $scripts "$($layers[$name].Dir)/$_.asmdef")) })
# Unity does not import a file or folder whose name starts with "." or ends with "~" (Samples~, Documentation~), so an .asmdef
# there declares no assembly and an .asmref there hands nothing to one.
function Test-UnityIgnored([string]$rel) { return $rel -match '(^|/)(\.[^/]*|[^/]*~)(/|$)' }
if ($writeCode -and (Test-Path -LiteralPath $assets -PathType Container)) {
    # A folder that differs only in letter case ("Assets/scripts") is the same folder on Windows and macOS and another one on Linux.
    $expectedFolders = New-Object System.Collections.Generic.List[object]
    $expectedFolders.Add(@($assets, "Scripts"))
    foreach ($name in $layers.Keys) { $expectedFolders.Add(@($scripts, $layers[$name].Dir.Split('/')[0])) }
    foreach ($pair in $expectedFolders) {
        if (-not (Test-Path -LiteralPath $pair[0] -PathType Container)) { continue }
        $variant = @(Get-ChildItem -LiteralPath $pair[0] -Directory | Where-Object { $_.Name -ieq $pair[1] -and $_.Name -cne $pair[1] }) | Select-Object -First 1
        if ($variant) {
            Stop-Scaffold "A folder named '$($variant.Name)' exists where '$($pair[1])' is expected ($($variant.FullName.Substring($ProjectPath.Length + 1))). The two are one folder on Windows and macOS but two on Linux. Rename it to '$($pair[1])' first. Nothing was written."
        }
    }

    $layerRoots = @($layers.Keys | ForEach-Object { "Assets/Scripts/$($layers[$_].Dir)/" })
    $assetFiles = @(Get-ChildItem -LiteralPath $assets -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $codeExtensions -contains $_.Extension.ToLowerInvariant() })

    # A folder whose .asmref names a layer assembly that is already in place is part of that layer: its scripts compile into the
    # layer's assembly, so they are not counted as code outside the layers. Unity writes the reference as the assembly's name or
    # as "GUID:<guid of the asmdef>" (the Inspector's default), which is read from the .meta beside the layer's asmdef.
    $layerGuids = @{}
    foreach ($name in $layers.Keys) {
        $metaPath = Join-Path $scripts "$($layers[$name].Dir)/$Prefix.$name.asmdef.meta"
        if ((Test-Path -LiteralPath $metaPath -PathType Leaf) -and [IO.File]::ReadAllText($metaPath) -match '(?m)^guid:\s*([0-9a-fA-F]{32})\s*$') {
            $layerGuids[$matches[1].ToLowerInvariant()] = "$Prefix.$name"
        }
    }
    $joinedRoots = @()
    foreach ($file in $assetFiles) {
        if ($file.Extension.ToLowerInvariant() -ne ".asmref") { continue }
        $rel = $file.FullName.Substring($ProjectPath.Length + 1).Replace('\', '/')
        if (Test-UnityIgnored $rel) { continue }
        $target = if ([IO.File]::ReadAllText($file.FullName) -match '"reference"\s*:\s*"([^"]+)"') { $matches[1] } else { "" }
        if ($target -match '^GUID:([0-9a-fA-F]{32})$') { $target = $layerGuids[$matches[1].ToLowerInvariant()] }
        if ($target -and $ourAssemblies -contains $target -and $newAssemblies -notcontains $target) { $joinedRoots += $rel.Substring(0, $rel.LastIndexOf('/') + 1) }
    }

    $byFolder = @{}
    $outside = 0
    $clash = $null
    foreach ($file in $assetFiles) {
        $extension = $file.Extension.ToLowerInvariant()
        $rel = $file.FullName.Substring($ProjectPath.Length + 1).Replace('\', '/')
        if ($extension -eq ".asmref") {
            # Wherever it sits: one inside a layer folder that is being written was already refused above as foreign code.
            if (-not (Test-UnityIgnored $rel) -and [IO.File]::ReadAllText($file.FullName) -match '"reference"\s*:\s*"([^"]+)"' -and $newAssemblies -contains $matches[1]) { $captures += "$rel (reference '$($matches[1])')" }
            continue
        }
        $inLayer = @($layerRoots | Where-Object { $rel.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        if ($extension -eq ".asmdef") {
            # Unity refuses two assemblies with one name, wherever they sit and whatever the file is called:
            # the name that counts is the "name" inside the asmdef.
            if (-not $inLayer -and -not (Test-UnityIgnored $rel)) {
                $declared = if ([IO.File]::ReadAllText($file.FullName) -match '"name"\s*:\s*"([^"]+)"') { $matches[1] } else { $file.BaseName }
                if ($ourAssemblies -contains $declared -or $ourAssemblies -contains $file.BaseName) { $duplicates += "$rel (assembly name '$declared')" }
            }
            continue
        }
        if (-not $inLayer) { $inLayer = @($joinedRoots | Where-Object { $rel.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 }
        if ($inLayer -or $rel -match '^Assets/(Plugins|ThirdParty|TutorialInfo|Samples|TextMesh Pro|StreamingAssets)/') { continue }
        $outside++
        $parts = $rel.Split('/')
        $folder = if ($parts.Count -ge 3) { "$($parts[0])/$($parts[1])" } else { "Assets" }
        $byFolder[$folder] = 1 + [int]$byFolder[$folder]
        # A type named exactly like the prefix makes "<Prefix>.Core" ambiguous. Unity wants a type's file named after it, so only that file is read.
        if (-not $clash -and $file.BaseName -ceq $Prefix) {
            $typePattern = '(?m)^\s*(?:(?:public|internal|private|protected|static|sealed|abstract|partial|readonly|ref)\s+)*(?:class|struct|enum|interface)\s+' + [regex]::Escape($Prefix) + '\b'
            if ([IO.File]::ReadAllText($file.FullName) -cmatch $typePattern) { $clash = $rel }
        }
    }
    if ($outside -gt 0) {
        $top = @($byFolder.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Key): $($_.Value)" }) -join ", "
        $outsideLine = "$outside outside the layer folders ($top)"
        # Not on a later run: -Adopted only shapes the rule docs as they are written. Once docs/coding-guidelines.md exists
        # (with the adopted note or without it) the option changes nothing, so the advice would lead nowhere.
        $rulesWritten = Test-Path -LiteralPath (Join-Path $ProjectPath "docs/coding-guidelines.md") -PathType Leaf
        if (-not $rulesAdopted -and -not $rulesWritten) {
            $warnings.Add("$outside script(s) already exist outside the layer folders ($top). If they are this project's own code, run with -Adopted: the rule docs are then marked as adopted (existing code wins where they differ) and the naming rules stay out of .editorconfig. Ignore this for third-party or sample code.")
        }
    }
    if ($clash) {
        $warnings.Add("A type named '$Prefix' exists ($clash): it clashes with the $Prefix.* namespaces. Scripts outside the layer folders then cannot write 'using $Prefix.Core;' (error CS0426: the compiler takes '$Prefix' for that type). Pick another -Prefix, or rename the type.")
    }
}

# Options that only shape a file as it is written do nothing once that file exists (existing files are never changed). Say so,
# rather than print the option in the header and leave the caller to believe it was applied.
$guidelinesPath = Join-Path $ProjectPath "docs/coding-guidelines.md"
if ($Adopted -and -not $DocsOnly -and (Test-Path -LiteralPath $guidelinesPath -PathType Leaf) -and
    ([IO.File]::ReadAllText($guidelinesPath) -notmatch 'Adopted into an existing project')) {
    $warnings.Add("No effect on the rule docs: -Adopted. docs/coding-guidelines.md already exists without the adopted note, and existing files are never changed. To mark the rules as adopted now, add the note by hand (the skill's templates/docs/coding-guidelines.md shows it).")
}
$applyRel = "Editor/ProjectSetup/ApplyProjectSettings.cs"
$applyPath = Join-Path $scripts $applyRel
if (Test-Path -LiteralPath $applyPath -PathType Leaf) {
    if (-not $DocsOnly) {
        $unapplied = @()
        if ($Product -or $Company) { $unapplied += "-Product/-Company" }
        if ($FastPlayMode) { $unapplied += "-FastPlayMode" }
        if ($unapplied.Count -gt 0) {
            $warnings.Add("No effect on Apply Defaults: $($unapplied -join ', '). Assets/Scripts/$applyRel already exists, and existing files are never changed. Edit the values at the top of that file instead (the product and company names, the Domain Reload switch).")
        }
    }
    # Earlier versions of this skill wrote an Apply Defaults that also set game-specific Player Settings. A project set up back
    # then still has that file: running the menu again would put those values back over whatever the project has chosen since.
    if (Test-OurCode $applyRel) {
        $applyText = [IO.File]::ReadAllText($applyPath)
        $stillSets = @()
        if ($applyText -match 'PlayerSettings\.colorSpace\s*=') { $stillSets += "color space" }
        if ($applyText -match 'PlayerSettings\.defaultInterfaceOrientation\s*=') { $stillSets += "screen orientation" }
        if ($applyText -match 'activeInputHandler') { $stillSets += "Active Input Handling" }
        if ($stillSets.Count -gt 0) {
            $warnings.Add("Assets/Scripts/$applyRel was written by an earlier version of this skill: its Apply Defaults still sets $($stillSets -join ', ') every time it runs, which the current version leaves to the project. The file was left as it is. Before running Apply Defaults again, check that the values in that file are still what the project wants, or remove those lines from it.")
        }
    }
}

# Embedded packages declare assemblies too.
$packagesDir = Join-Path $ProjectPath "Packages"
if ($writeCode -and (Test-Path -LiteralPath $packagesDir -PathType Container)) {
    foreach ($file in @(Get-ChildItem -LiteralPath $packagesDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -eq ".asmdef" -or $_.Extension -eq ".asmref" })) {
        $rel = $file.FullName.Substring($ProjectPath.Length + 1).Replace('\', '/')
        $text = [IO.File]::ReadAllText($file.FullName)
        if ($file.Extension -eq ".asmref") {
            if (-not (Test-UnityIgnored $rel) -and $text -match '"reference"\s*:\s*"([^"]+)"' -and $newAssemblies -contains $matches[1]) { $captures += "$rel (reference '$($matches[1])')" }
        }
        elseif (-not (Test-UnityIgnored $rel) -and $text -match '"name"\s*:\s*"([^"]+)"' -and $ourAssemblies -contains $matches[1]) {
            $duplicates += "$rel (assembly name '$($matches[1])')"
        }
    }
}
if ($writeCode -and $duplicates.Count -gt 0) {
    Stop-Scaffold ("An assembly with a layer's name already exists outside the layer folders, and Unity refuses two assemblies with one name:`n  " + ($duplicates -join "`n  ") +
        "`nNothing was written. Pick another -Prefix, or use -DocsOnly if this project already has its own structure.")
}
if ($writeCode -and $captures.Count -gt 0) {
    Stop-Scaffold ("An assembly reference file (.asmref) names an assembly this setup would create, so the scripts in its folder would be compiled into the new layer assembly:`n  " + ($captures -join "`n  ") +
        "`nNothing was written. Pick another -Prefix, or remove or retarget the .asmref first.")
}
# A grown project gets only the test assembly it never had. If the project has made one of its own under that name since, or an
# .asmref names it, writing ours would give Unity two assemblies with one name or hand it scripts it never saw: leave it out and say so.
if ($addTestsOnly) {
    $testAssemblies = @($layers.Keys | Where-Object { $layers[$_].Test } | ForEach-Object { "$Prefix.$_" })
    $taken = @()
    foreach ($root in @($assets, $packagesDir)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -eq ".asmdef" -or $_.Extension -eq ".asmref" })) {
            $rel = $file.FullName.Substring($ProjectPath.Length + 1).Replace('\', '/')
            if (Test-UnityIgnored $rel) { continue }
            $key = if ($file.Extension -eq ".asmref") { "reference" } else { "name" }
            if ([IO.File]::ReadAllText($file.FullName) -match ('"' + $key + '"\s*:\s*"([^"]+)"') -and $testAssemblies -contains $matches[1]) { $taken += "$rel ($key '$($matches[1])')" }
        }
    }
    if ($taken.Count -gt 0) {
        $addTestsOnly = $false
        $warnings.Add("The test assembly was NOT added: its name is already in use in this project ($($taken -join '; ')), and Unity refuses two assemblies with one name. If that is the project's own test assembly, nothing more is needed; otherwise rename or remove it and run the scaffold again.")
    }
}

# ---------- Unity Editor (read-only: is this project open right now?) ----------
$editorLine = "not running on this project"
$instancePath = Join-Path $ProjectPath "Library/EditorInstance.json"
if (Test-Path -LiteralPath $instancePath) {
    $instance = [IO.File]::ReadAllText($instancePath)
    $editorPid = if ($instance -match '"process_id"\s*:\s*(\d{1,9})\b') { [int]$matches[1] } else { 0 }
    $editorVersion = if ($instance -match '"version"\s*:\s*"([^"]+)"') { $matches[1] } else { "version unknown" }
    $process = if ($editorPid -gt 0) { Get-Process -Id $editorPid -ErrorAction SilentlyContinue } else { $null }
    # Exactly "Unity": the id of a session that crashed may by now belong to Unity Hub or another Unity-named helper.
    if ($process -and $process.ProcessName -match '^Unity(\.exe)?$') {
        $editorLine = "OPEN on this project (Unity $editorVersion, pid $editorPid; an Editor window or a batch-mode run). Work through it or wait for it: do not start another Editor or batch-mode run on this project."
    }
    else { $editorLine = "not running on this project (Library/EditorInstance.json is left over from a session that did not exit cleanly)" }
}

# ---------- git (read-only: only to decide what the generated files should say) ----------
# Only plumbing that reads. In particular no "git lfs ..." command: git-lfs writes to .git/config the first time it runs in a repository.
$hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
function Invoke-Git([string[]]$gitArgs) {
    if (-not $hasGit) { return @{ Ok = $false; Code = -1; Lines = @() } }
    $ErrorActionPreference = "Continue" # Windows PowerShell 5.1 turns native stderr into a terminating error under "Stop"
    $out = & git -C $ProjectPath -c core.quotepath=off @gitArgs 2>$null
    return @{ Ok = ($LASTEXITCODE -eq 0); Code = $LASTEXITCODE; Lines = @($out | Where-Object { $_ }) }
}
$inRepo = (Invoke-Git @("rev-parse", "--is-inside-work-tree")).Ok
if (-not $inRepo -and (Test-Path -LiteralPath (Join-Path $ProjectPath ".git"))) {
    $why = if ($hasGit) { "git could not read it" } else { "git is not on PATH" }
    $warnings.Add("This folder has a .git entry but $why, so the stable branch and the LFS state were not detected and defaults are used. Pass -StableBranch and -Lfs on|off to state them.")
}
$hasHead = $inRepo -and (Invoke-Git @("rev-parse", "--verify", "-q", "HEAD")).Ok
# Non-empty when the Unity project is a subfolder of the repository rather than its top folder.
$repoPrefix = if ($inRepo) { "$(@((Invoke-Git @("rev-parse", "--show-prefix")).Lines)[0])" } else { "" }

function Get-StableBranch {
    if ($StableBranch) { return $StableBranch }
    if (-not $inRepo) { return "main" }
    $head = Invoke-Git @("symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD")
    if ($head.Ok -and $head.Lines.Count -gt 0) {
        $name = $head.Lines[0] -replace '^origin/', ''
        if ($name -ne "develop") { return $name }
    }
    # Local first, then origin: a fresh clone has only its default branch locally, and that may be develop.
    foreach ($scope in @("refs/heads", "refs/remotes/origin")) {
        foreach ($candidate in @("main", "master")) {
            if ((Invoke-Git @("show-ref", "--verify", "--quiet", "$scope/$candidate")).Ok) { return $candidate }
        }
    }
    # No main or master: a repository with no commits yet, or with a single branch, still names its stable branch through HEAD.
    $current = Invoke-Git @("symbolic-ref", "--short", "-q", "HEAD")
    $branches = @((Invoke-Git @("for-each-ref", "--format=%(refname:short)", "refs/heads")).Lines)
    if ($current.Ok -and $current.Lines.Count -gt 0) {
        $name = $current.Lines[0]
        $onlyBranch = ($branches.Count -eq 0) -or ($branches.Count -eq 1 -and $branches[0] -eq $name)
        if ($onlyBranch -and $name -ne "develop") { return $name }
    }
    $warnings.Add("Stable branch not detected (no origin default branch, no main or master): the docs say 'main'. Pass -StableBranch <name> if the release branch is called something else.")
    return "main"
}
$stable = Get-StableBranch
if ($hasHead) {
    $hasDevelop = (Invoke-Git @("show-ref", "--verify", "--quiet", "refs/heads/develop")).Ok -or (Invoke-Git @("show-ref", "--verify", "--quiet", "refs/remotes/origin/develop")).Ok
    if (-not $hasDevelop) {
        $warnings.Add("This repository has no develop branch. docs/collaboration.md and the ship-to-develop skill assume '$stable' + develop: create develop with the user's OK, or rewrite those two files for the branch flow the team uses.")
    }
}

# Git LFS: adding LFS attributes to a repository whose binaries are already committed as plain files makes every one of them
# show as modified. In that case leave the entries out and say so; routing them through LFS later is a deliberate migration.
$gitattributesTemplate = [IO.File]::ReadAllText((Join-Path $templates "gitattributes"), [Text.Encoding]::UTF8)
$useLfs = $true
$lfsReason = ""
if ($Lfs -eq "off") { $useLfs = $false; $lfsReason = "left out on request (-Lfs off)." }
elseif ($Lfs -eq "auto" -and $hasHead) {
    $extensions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in ($gitattributesTemplate -split "`r?`n")) {
        if ($line -match '^\*(\.\S+)\s+filter=lfs\b') { [void]$extensions.Add($matches[1]) }
    }
    # Committed files under this project, minus the ones the repository's attributes already route through LFS.
    # Both lists are relative to the repository root: the repository may hold LFS files outside this project folder.
    $lfsPaths = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($file in (Invoke-Git @("ls-files", "--full-name", ":(top,attr:filter=lfs)")).Lines) { [void]$lfsPaths.Add($file) }
    $count = 0
    foreach ($file in (Invoke-Git @("ls-tree", "-r", "--name-only", "--full-name", "HEAD")).Lines) {
        $dot = $file.LastIndexOf('.')
        if ($dot -ge 0 -and $extensions.Contains($file.Substring($dot)) -and -not $lfsPaths.Contains($file)) { $count++ }
    }
    if ($count -gt 0) {
        $useLfs = $false
        $lfsReason = "$count binary file(s) are already committed without LFS in this repository. Routing them through LFS is a history migration (git lfs migrate), not just new attribute lines."
        $warnings.Add("Git LFS entries left out of .gitattributes: $count binary file(s) are already committed without LFS (they would all show as modified). Use -Lfs on to add them anyway.")
    }
}

function Remove-LfsEntries([string]$text, [string]$reason) {
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $kept = New-Object System.Collections.Generic.List[string]
    $noted = $false
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^[^#\s]\S*\s+filter=lfs\b') { continue }
        if (-not $noted -and $line -match '^# Unity source files') { $kept.Add("# Git LFS entries omitted: $reason"); $kept.Add(""); $noted = $true }
        $kept.Add($line)
    }
    if (-not $noted) { $kept.Insert(0, ""); $kept.Insert(0, "# Git LFS entries omitted: $reason") }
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
$useNaming = if ($NamingRules -eq "auto") { -not $rulesAdopted } else { $NamingRules -eq "on" }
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
function Get-PlayerSetting([string]$key) {
    $settingsPath = Join-Path $ProjectPath "ProjectSettings/ProjectSettings.asset"
    if (-not (Test-Path -LiteralPath $settingsPath)) { return "" }
    $text = [IO.File]::ReadAllText($settingsPath)
    if ($text -notmatch ('(?m)^\s*' + $key + ':[ \t]*(.+?)\s*$')) { return "" }
    $value = $matches[1]
    if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) {
        $value = $value.Substring(1, $value.Length - 2)
        try { $value = [regex]::Unescape($value) } catch { } # Unity writes non-ASCII names as \uXXXX
    }
    elseif ($value.Length -ge 2 -and $value.StartsWith("'") -and $value.EndsWith("'")) {
        $value = $value.Substring(1, $value.Length - 2).Replace("''", "'")
    }
    return $value.Trim()
}
$currentProduct = Get-PlayerSetting "productName"
$currentCompany = Get-PlayerSetting "companyName"
$productDisplay = if ($Product) { $Product } elseif ($currentProduct) { $currentProduct } else { Split-Path -Leaf $ProjectPath }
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

# ---------- text helpers ----------
# Invariant culture: with a Thai or Arabic calendar as the user's culture, a plain Get-Date -Format would write the year 2569 or 1448.
$today = (Get-Date).ToString("yyyy-MM-dd", [Globalization.CultureInfo]::InvariantCulture)
function Fill([string]$text) {
    $text = $text.Replace("{{PREFIX}}", $Prefix).Replace("{{PRODUCT_DISPLAY}}", $productDisplay).Replace("{{PRODUCT}}", $Product).Replace("{{COMPANY}}", $Company)
    $text = $text.Replace("{{DATE}}", $today).Replace("{{STABLE_BRANCH}}", $stable).Replace("{{COMPOSITION_ROOT}}", $compositionRootText)
    return $text.Replace("{{DISABLE_DOMAIN_RELOAD}}", $(if ($FastPlayMode) { "true" } else { "false" }))
}

# A template line may end in a marker that says when it applies; the marker never reaches the output.
#   {{NEW}}           layers and starter code are part of this project (full scaffold, or a project this skill set up earlier)
#   {{ADOPT}}         -DocsOnly: no layers or starter code were added
#   {{EXISTING}}      the project has code of its own that the rules were not written from (-DocsOnly or -Adopted)
#   {{EXISTING_NEW}}  -Adopted without -DocsOnly: starter code was added beside existing code
#   {{NAMING}} / {{NO_NAMING}}  .editorconfig carries the naming rules, or not
$modeKeeps = @{
    "NEW" = (-not $DocsOnly); "ADOPT" = [bool]$DocsOnly; "EXISTING" = $rulesAdopted; "EXISTING_NEW" = [bool]($Adopted -and -not $DocsOnly)
    "NAMING" = [bool]$useNaming; "NO_NAMING" = (-not $useNaming)
}
$modePattern = '\{\{(' + (@($modeKeeps.Keys) -join '|') + ')\}\}'
function Select-Mode([string]$text) {
    if ($text -notmatch $modePattern) { return $text }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match ('^(.*?)\s*' + $modePattern + '\s*$')) {
            if ($modeKeeps[$matches[2]]) { $out.Add($matches[1]) }
            continue
        }
        $out.Add($line)
    }
    return ($out -join $nl)
}

# Remove what mentions a skipped layer from the generated docs: its table rows and diagram lines, and its name in the
# "References" cell of the rows that stay (the asmdefs written above no longer reference it).
$mermaidIds = @{ "Data" = "DATA"; "UI" = "UI"; "Persistence" = "PERS" }
function Strip-Skipped([string]$text) {
    if ($Skip.Count -eq 0) { return $text }
    $out = New-Object System.Collections.Generic.List[string]
    $inMermaid = $false
    $rowStart = '^\|\s*`' + [regex]::Escape($Prefix) + '\.'
    foreach ($line in ($text -split "`n")) {
        if ($line -match '^```mermaid') { $inMermaid = $true }
        elseif ($inMermaid -and $line -match '^```') { $inMermaid = $false }
        $drop = $false
        foreach ($s in $Skip) {
            if ($line -match ('^\|\s*`' + [regex]::Escape("$Prefix.$s") + '`')) { $drop = $true }
            if ($inMermaid -and $line -match ('\b' + $mermaidIds[$s] + '\b')) { $drop = $true }
        }
        if ($drop) { continue }
        if ($line -match $rowStart) {
            $cells = $line -split '\|'
            $last = $cells.Count - 1
            while ($last -gt 0 -and $cells[$last].Trim() -eq "") { $last-- }
            foreach ($s in $Skip) { $cells[$last] = $cells[$last] -creplace (',\s*' + $s + '\b'), '' }
            $line = $cells -join '|'
        }
        $out.Add($line)
    }
    return ($out -join "`n")
}

function Render([string]$text, [bool]$isDocs) {
    $text = Select-Mode (Fill $text)
    if ($isDocs) { $text = Strip-Skipped $text }
    return $text
}

# The first line that carries text; the provenance comment the templates start with does not count.
$docMarker = "Written by the unity-project-setup skill"
function First-Line([string]$text) {
    foreach ($line in ($text -split "`r?`n")) { if ($line.Trim() -and -not $line.TrimStart().StartsWith("<!--")) { return $line.Trim() } }
    return ""
}

# An existing file is never changed. When that leaves the setup incomplete (rules nobody points to, Unity folders not ignored),
# say exactly what is missing so it can be merged by hand instead of being skipped silently.
function Get-MergeNote([string]$rel, [string]$existing) {
    switch ($rel) {
        "AGENTS.md" { if ($existing -notmatch 'coding-guidelines\.md') { return "does not point to the new docs (docs/coding-guidelines.md, collaboration.md, workflow.md)" } }
        "CLAUDE.md" { if ($existing -notmatch 'AGENTS\.md') { return "does not import AGENTS.md" } }
        "docs/README.md" { if ($existing -notmatch 'coding-guidelines\.md') { return "does not list the new documents" } }
        ".gitattributes" {
            $gaps = @()
            if ($existing -notmatch 'unityyamlmerge') { $gaps += "no Unity smart-merge entries" }
            if ($useLfs -and $existing -notmatch '(?m)^[^#\r\n]*\blfs\b') { $gaps += "no Git LFS entries" }
            if ($gaps.Count -gt 0) { return "has $($gaps -join ' and '); the template was not merged in" }
            # Git honours [attr] macros only in the .gitattributes at the top of the repository.
            if ($repoPrefix -and $existing -match '(?m)^\[attr\]') { return "defines [attr] macros, which git ignores below the top of the repository: the entries that use them (LFS, smart merge, line endings) have no effect here. Write the attributes out on each pattern" }
        }
        ".gitignore" {
            # Compare by what is ignored, not line by line: a hand-written "Library/" covers the template's "/[Ll]ibrary/".
            $probes = [ordered]@{
                "Library/" = "Library/probe"; "Temp/" = "Temp/probe"; "Obj/" = "obj/probe"; "Logs/" = "Logs/probe"; "UserSettings/" = "UserSettings/probe"
                "*.csproj" = "probe.csproj"; "*.sln" = "probe.sln"
                ".claude/settings.local.json" = ".claude/settings.local.json"; ".claude/launch.json" = ".claude/launch.json"
            }
            $uncovered = @()
            $asked = $false
            if ($inRepo) {
                # git itself answers (reading only; the user's global excludes are left out so the answer holds for teammates too).
                $asked = $true
                foreach ($label in $probes.Keys) {
                    $answer = Invoke-Git @("-c", "core.excludesFile=", "check-ignore", "-q", "--no-index", $probes[$label])
                    if ($answer.Code -eq 1) { $uncovered += $label }
                    elseif ($answer.Code -ne 0) { $asked = $false; $uncovered = @(); break }
                }
            }
            if (-not $asked) {
                # No repository to ask: reduce "/[Uu]ser[Ss]ettings/", "UserSettings/" and "**/usersettings/**" to "usersettings".
                $entries = @($existing -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") } |
                    ForEach-Object { (($_ -replace '\[(\w)\w\]', '$1') -replace '^(\*\*/|/)+', '').TrimEnd('/', '*').ToLowerInvariant() })
                $wholeClaudeDir = $entries -contains ".claude"
                foreach ($label in $probes.Keys) {
                    $wanted = $label.TrimEnd('/').ToLowerInvariant()
                    if ($entries -contains $wanted) { continue }
                    if ($label.StartsWith(".claude/") -and $wholeClaudeDir) { continue }
                    $uncovered += $label
                }
            }
            if ($uncovered.Count -gt 0) { return "does not ignore: " + ($uncovered -join "  ") }
        }
    }
    return ""
}

# ---------- plan ----------
# Everything is planned first and written afterwards, so a path problem is found before the first file exists.
$ops = New-Object System.Collections.Generic.List[object]
function Ensure-Dir([string]$path) { $ops.Add(@{ Kind = "dir"; Path = $path }) }
function Write-NewFile([string]$path, [string]$content) { $ops.Add(@{ Kind = "file"; Path = $path; Content = $content }) }

if ($writeCode) {
    # 1. asset folders
    foreach ($d in @("Art", "Audio", "Data", "Materials", "Prefabs", "Scenes", "Settings", "Shaders", "ThirdParty")) {
        Ensure-Dir (Join-Path $assets $d)
    }
}
if ($writeCode -or $addTestsOnly) {
    # 2. asmdefs
    foreach ($name in $layers.Keys) {
        if ($Skip -contains $name) { continue }
        $def = $layers[$name]
        if ($def.Test -and -not $writeTests) { continue }
        if ($addTestsOnly -and -not $def.Test) { continue }
        $dir = Join-Path $scripts $def.Dir
        Ensure-Dir $dir
        Write-NewFile (Join-Path $dir "$Prefix.$name.asmdef") (Build-Asmdef $name $def)
    }
}

# 3. template files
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

function Copy-Tree([string]$srcRoot, [string]$dstRoot, [bool]$isDocs, [bool]$testsOnly) {
    Get-ChildItem -LiteralPath $srcRoot -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($srcRoot.Length + 1)
        $isTestFile = $rel -match '(^|[\\/])Tests[\\/]'
        if ($isTestFile -and -not $writeTests) { return }
        if ($testsOnly -and -not $isTestFile) { return }
        $text = Render ([IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)) $isDocs
        Write-NewFile (Join-Path $dstRoot $rel) $text
    }
}
Copy-Tree (Join-Path $templates "docs") (Join-Path $ProjectPath "docs") $true $false
if ($writeCode) { Copy-Tree $codeTemplates $scripts $false $false }
elseif ($addTestsOnly) { Copy-Tree $codeTemplates $scripts $false $true }
Copy-Tree (Join-Path $templates "claude") (Join-Path $ProjectPath ".claude") $false $false

# A file where a folder has to go (or the reverse), or a path Windows PowerShell 5.1 cannot write, would stop the run halfway.
# Refuse before writing anything.
$blocked = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$legacyPathLimit = ($PSVersionTable.PSVersion.Major -lt 6)
foreach ($op in $ops) {
    $relPath = $op.Path.Substring($ProjectPath.Length + 1)
    if ($op.Kind -eq "file" -and (Test-Path -LiteralPath $op.Path -PathType Container)) {
        [void]$blocked.Add("$relPath is a folder where a file is expected")
    }
    $folder = if ($op.Kind -eq "dir") { $op.Path } else { [IO.Path]::GetDirectoryName($op.Path) }
    if ($legacyPathLimit -and -not (Test-Path -LiteralPath $op.Path) -and ($op.Path.Length -ge 260 -or $folder.Length -ge 248)) {
        [void]$blocked.Add("$relPath would be $($op.Path.Length) characters long, more than Windows PowerShell 5.1 can write. Move the project to a shorter path, or run the scaffold with PowerShell 7 (pwsh)")
    }
    while ($folder -and $folder.Length -gt $ProjectPath.Length) {
        if (Test-Path -LiteralPath $folder -PathType Leaf) {
            [void]$blocked.Add("$($folder.Substring($ProjectPath.Length + 1)) is a file where a folder is expected")
            break
        }
        $folder = [IO.Path]::GetDirectoryName($folder)
    }
}
if ($blocked.Count -gt 0) {
    Stop-Scaffold ("Cannot write here:`n  " + (@($blocked) -join "`n  ") + "`nNothing was written.")
}

# ---------- write ----------
if ($DryRun) { Write-Output "[dry run] nothing is written" }
Write-Output "Project : $ProjectPath"
$modeLabel = if ($DocsOnly) { "docs only (existing project: no folders, asmdefs or starter code)" }
    elseif ($grown -and $addTestsOnly) { "re-run on a project this skill set up earlier (only missing docs and rule files are written, plus the test assembly it never got; other asmdefs and code are left as they are)" }
    elseif ($grown) { "re-run on a project this skill set up earlier (only missing docs and rule files are written; asmdefs and starter code are left as they are)" }
    elseif ($setUpEarlier) { "re-run on a project this skill set up earlier (the layer folders hold only the starter code: whatever is missing is written, existing files are left as they are)" }
    elseif ($Adopted) { "full scaffold beside existing code (rule docs marked as adopted)" }
    else { "full scaffold" }
Write-Output "Mode    : $modeLabel"
$productLabel = if ($Product) { $Product } else { "(keep current: $productDisplay)" }
$companyLabel = if ($Company) { $Company } elseif ($currentCompany) { "(keep current: $currentCompany)" } else { "(keep current)" }
if ($DocsOnly) {
    Write-Output "Prefix  : $Prefix$prefixNote   Game name in the docs: $productDisplay"
    Write-Output "Docs    : composition root $(if ($CompositionRoot) { $CompositionRoot } else { '(not named)' })"
}
else {
    Write-Output "Prefix  : $Prefix$prefixNote   Product: $productLabel   Company: $companyLabel"
    Write-Output "URP     : $useUrp   Skip: $(if ($Skip.Count) { $Skip -join ', ' } else { '(none)' })   Fast Play Mode: $([bool]$FastPlayMode)"
}
if ($outsideLine) { Write-Output "Scripts : $outsideLine" }
$gitState = "no repository here"
if ($inRepo) {
    $branch = Invoke-Git @("symbolic-ref", "--short", "-q", "HEAD")
    $gitState = if ($branch.Ok -and $branch.Lines.Count -gt 0) { "on branch '$($branch.Lines[0])'" } else { "HEAD detached (on no branch)" }
    if ($repoPrefix) { $gitState += " (project in the repository subfolder $($repoPrefix.TrimEnd('/')))" }
}
Write-Output "Git     : $gitState   stable branch '$stable'   LFS entries: $(if ($useLfs) { 'yes' } else { 'no' })   Naming rules in .editorconfig: $(if ($useNaming) { 'yes' } else { 'no' })"
Write-Output "Editor  : $editorLine"
Write-Output ""

$created = 0; $skipped = 0
$createdCode = 0   # asmdefs and scripts under Assets/: only these give Unity something new to compile
$wroteGuidelines = $false
$merges = New-Object System.Collections.Generic.List[string]
try {
    foreach ($op in $ops) {
        $rel = $op.Path.Substring($ProjectPath.Length + 1)
        if ($op.Kind -eq "dir") {
            if (Test-Path -LiteralPath $op.Path) { continue }
            Write-Output "DIR    $rel"
            if (-not $DryRun) { New-Item -ItemType Directory -Force -Path $op.Path | Out-Null }
            continue
        }
        $key = $rel.Replace('\', '/')
        if (Test-Path -LiteralPath $op.Path) {
            $skipped++
            $existing = [IO.File]::ReadAllText($op.Path)
            # Under docs/, a file with the same name is the project's own document unless it carries the template's provenance
            # comment (which survives translation and rewriting) or, for files from before that comment existed, the template's
            # title. The game's name in a title may have changed since, so it is not part of the comparison.
            $isOwn = $false
            if ($key.StartsWith("docs/") -and $key -ne "docs/README.md" -and -not $existing.Contains($docMarker)) {
                $titlePattern = '^' + [regex]::Escape((First-Line $op.Content)).Replace([regex]::Escape($productDisplay), '.*') + '$'
                $isOwn = (First-Line $existing) -notmatch $titlePattern
            }
            if ($isOwn) { Write-Output "SKIP   $rel (exists: the project's own document, the template's version was not written)" }
            else { Write-Output "SKIP   $rel (exists)" }
            $note = Get-MergeNote $key $existing
            if ($note) {
                Write-Output "MERGE  $rel $note"
                $merges.Add("$rel - $note")
            }
            continue
        }
        Write-Output "WRITE  $rel"
        $created++
        if ($key.StartsWith("Assets/")) { $createdCode++ }
        if ($key -eq "docs/coding-guidelines.md") { $wroteGuidelines = $true }
        if (-not $DryRun) {
            New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($op.Path)) | Out-Null
            [IO.File]::WriteAllText($op.Path, $op.Content, $utf8NoBom)
        }
    }
}
catch {
    Write-Output "ERROR  Stopped while writing, after $created file(s): $($_.Exception.Message)"
    Write-Output "       No existing file was changed. Fix the cause and run again: it writes only what is still missing."
    exit 1
}

# ---------- summary ----------
Write-Output ""
Write-Output "Done: $created file(s) $(if ($DryRun) { 'would be written' } else { 'written' }), $skipped skipped (already existed)."
foreach ($w in $warnings) { Write-Output "WARN   $w" }
if ($merges.Count -gt 0) {
    Write-Output "Merge by hand (existing files are never changed by this script):"
    foreach ($m in $merges) { Write-Output "  $m" }
}
$next = @()
# On a later run that wrote no code there is nothing new for Unity to compile or apply.
if ($writeCode -and ($createdCode -gt 0 -or -not $setUpEarlier)) { $next += "let Unity compile, run Tools > Project Setup > Apply Defaults, save the project (File > Save Project) and run the EditMode tests" }
elseif ($addTestsOnly -and $createdCode -gt 0) { $next += "let Unity compile and run the EditMode tests" }
if ($rulesAdopted -and $wroteGuidelines) { $next += "check the adopted rules against the existing code (the 'Adopted' table at the top of docs/coding-guidelines.md)" }
if ($merges.Count -gt 0) { $next += "merge the files listed above" }
if ($next.Count -eq 0) { $next += "nothing to compile or apply" }
Write-Output "Next   : $($next -join '; then ')."
