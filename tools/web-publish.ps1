<#
.SYNOPSIS
    Publishes a web build to the gh-pages branch, which GitHub Pages serves at
    https://xenonsin.github.io/LoveTactics/        (-Target release: build/web)
    https://xenonsin.github.io/LoveTactics/debug/  (-Target debug:   build/web-debug)

.DESCRIPTION
    The branch is rewritten, not appended to: every publish replaces gh-pages with a single
    ORPHAN commit and force-pushes it. That is deliberate. game.data is ~27 MB and changes with
    every content edit, so an accumulating branch would add 27 MB of permanently reachable blob
    to the repository each time it was published. One commit means one copy, and the branch
    carries no history worth keeping -- main has all of it.

    A publish replaces ONE of the two halves and carries the other over from the live branch
    untouched: the new orphan's index starts from the remote tree (read-tree, so the kept half's
    blobs are byte-identical and cost nothing), the target's half is dropped from it, and the fresh
    bundle is added in its place. A release publish therefore never takes /debug/ down, and a debug
    publish never touches the root. The bundle's .flavour stamp (written by web-build.ps1) must
    match the target, so a dev build cannot land at the root by accident.

    Nothing here touches the main working tree. The commit is assembled in a throwaway git
    worktree under the system temp directory and the worktree is removed afterwards, so an
    interrupted publish cannot leave the checkout on the wrong branch.

.EXAMPLE
    powershell -File tools/web-publish.ps1 -WhatIf   # stage and report, push nothing
    powershell -File tools/web-publish.ps1                  # release, to the site root
    powershell -File tools/web-publish.ps1 -Target debug    # dev build, to /debug/ only
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('release', 'debug')]
    [string]$Target = 'release',
    [string]$Branch = 'gh-pages',
    [string]$Remote = 'origin'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = Split-Path -Parent $PSScriptRoot
$WebRel = if ($Target -eq 'release') { 'build/web' } else { 'build/web-debug' }
$Web    = Join-Path $Root $WebRel
# Where the bundle sits on the branch. The release owns the root EXCEPT this one folder.
$SubDir = 'debug'
$Url    = 'https://xenonsin.github.io/LoveTactics/' + $(if ($Target -eq 'debug') { "$SubDir/" } else { '' })

# Deliberately NOT `2>&1`. Windows PowerShell wraps every stderr line from a native command in an
# ErrorRecord, and git writes ordinary progress there -- so under ErrorActionPreference 'Stop' the
# publish died on "Updating files: 55%" from a `git worktree add` that was working perfectly well.
# The exit code is the only honest signal; stderr is left to flow to the console where it belongs.
function Invoke-Git {
    param([string[]]$Arguments, [string]$In = $Root)
    $output = & git -C $In @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "web-publish: git $($Arguments -join ' ') failed (exit $LASTEXITCODE)"
    }
    return $output
}

# ---------------------------------------------------------------------------
# What we are about to publish
# ---------------------------------------------------------------------------

$buildCmd = if ($Target -eq 'release') { 'tools/web-build.ps1 -Release' } else { 'tools/web-build.ps1' }
if (-not (Test-Path (Join-Path $Web 'game.data'))) {
    throw "web-publish: $WebRel holds no game.data -- run $buildCmd first"
}
if (-not (Test-Path (Join-Path $Web '.nojekyll'))) {
    # Without it Pages runs the output through Jekyll, which drops underscore-prefixed paths.
    throw "web-publish: $WebRel has no .nojekyll -- rebuild with $buildCmd"
}
$stampPath = Join-Path $Web '.flavour'
$flavour   = if (Test-Path $stampPath) { ([System.IO.File]::ReadAllText($stampPath)).Trim() } else { '(none)' }
if ($flavour -ne $Target) {
    throw "web-publish: $WebRel is stamped '$flavour', not '$Target' -- rebuild with $buildCmd"
}

$sourceSha = (Invoke-Git @('rev-parse', '--short', 'HEAD')).Trim()
$dirty     = @(Invoke-Git @('status', '--porcelain')).Count -gt 0
$mb        = (Get-ChildItem $Web -Recurse -File -Force | Measure-Object -Property Length -Sum).Sum / 1MB

$where = if ($Target -eq 'debug') { "$Branch/$SubDir" } else { "$Branch (root)" }
Write-Host ("publishing {0} ({1:N1} MB, {2}) to {3}, built from {4}{5}" -f $WebRel, $mb, $Target, $where, $sourceSha, $(if ($dirty) { ' plus uncommitted changes' } else { '' }))

if (-not $PSCmdlet.ShouldProcess("$Remote/$Branch", "force-push the $Target web build")) { return }

# ---------------------------------------------------------------------------
# Assemble the commit somewhere harmless
# ---------------------------------------------------------------------------

$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("lovetactics-pages-" + [guid]::NewGuid().ToString('N').Substring(0, 8))

# The orphan is built on a THROWAWAY branch name and pushed by refspec, never on `gh-pages`
# itself. A publish leaves the local branch it checked out behind, so building on `gh-pages`
# works exactly once and every later run dies on "A branch named 'gh-pages' already exists" --
# with the bundle already staged and the worktree half made. The remote branch is what matters;
# the local name is scaffolding and is deleted below.
$temp = "pages-build-" + [guid]::NewGuid().ToString('N').Substring(0, 8)

try {
    Invoke-Git @('worktree', 'add', '--detach', $stage) | Out-Null

    # An orphan checkout keeps main's files in the index, so clear it before copying ours in --
    # otherwise the published branch carries the whole source tree alongside the bundle.
    Invoke-Git @('checkout', '--orphan', $temp) -In $stage | Out-Null
    Invoke-Git @('rm', '-rf', '--quiet', '.') -In $stage | Out-Null

    # Carry the half we are NOT publishing over from the live branch. Into the index only: the
    # kept files never touch the disk, so line-ending conversion cannot rewrite them on the way
    # back in. A branch that does not exist yet has nothing to keep.
    $live = @(Invoke-Git @('ls-remote', '--heads', $Remote, $Branch)).Count -gt 0
    if ($live) {
        # A private scratch ref, not refs/remotes/<remote>/...: $Remote may be a URL or a path.
        $ref = 'refs/web-publish/live'
        Invoke-Git @('fetch', '--quiet', $Remote, "+refs/heads/${Branch}:$ref") -In $stage | Out-Null
        Invoke-Git @('read-tree', $ref) -In $stage | Out-Null
        if ($Target -eq 'release') {
            Invoke-Git @('rm', '-r', '--cached', '--quiet', '--ignore-unmatch', '--', '.', ":(exclude)$SubDir") -In $stage | Out-Null
        } else {
            Invoke-Git @('rm', '-r', '--cached', '--quiet', '--ignore-unmatch', '--', $SubDir) -In $stage | Out-Null
        }
    }

    $dest = if ($Target -eq 'debug') { Join-Path $stage $SubDir } else { $stage }
    New-Item -ItemType Directory -Force $dest | Out-Null
    Copy-Item -Path (Join-Path $Web '*') -Destination $dest -Recurse -Force
    # The glob's handling of dotfiles is not to be relied on (an earlier note here said PowerShell
    # 5.1 skips them; measured, it copies them), so both are settled by name: .nojekyll is the whole reason this
    # branch renders at all and only matters at the root; .flavour is local bookkeeping.
    Copy-Item -Path (Join-Path $Web '.nojekyll') -Destination $stage -Force
    Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $dest '.flavour')
    if ($dest -ne $stage) { Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $dest '.nojekyll') }

    # Scoped to our half: the kept half is in the index but not on disk, and a bare `add -A`
    # would stage every one of those files as deleted.
    if ($Target -eq 'release') {
        Invoke-Git @('add', '-A', '--', '.', ":(exclude)$SubDir") -In $stage | Out-Null
    } else {
        Invoke-Git @('add', '-A', '--', $SubDir, '.nojekyll') -In $stage | Out-Null
    }
    Invoke-Git @('commit', '-m', "Publish the $Target web build from $sourceSha") -In $stage | Out-Null
    Invoke-Git @('push', '--force', $Remote, "${temp}:${Branch}") -In $stage | Out-Null

    Write-Host "pushed $Remote/$Branch -- $Url"
} finally {
    # --force because the orphan checkout leaves the worktree on a branch git would rather keep.
    # No 2>&1 here either: cleanup chatter on stderr must not become a terminating error and mask
    # whatever real failure sent us into this block.
    & git -C $Root worktree remove --force $stage | Out-Null
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue }
    # The scaffolding branch goes with it, so the next publish starts from the same clean slate
    # this one did.
    & git -C $Root branch -D $temp | Out-Null
    & git -C $Root update-ref -d refs/web-publish/live | Out-Null
}
