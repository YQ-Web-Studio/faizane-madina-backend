[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Repo,

    [Parameter(Mandatory)]
    [int]$PrNumber,

    [string]$LeadUser = 'YusufQuresh1',

    [int]$PollSeconds = 20,

    [int]$MaxWaitMinutes = 15,

    [ValidateSet('status', 'wait-ci', 'wait-pr-agent', 'trigger-coderabbit', 'wait-coderabbit', 'check-merge')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

function Invoke-Gh {
    param([Parameter(Mandatory)][string[]]$Arguments)

    $output = & gh @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $errText = ($output | ForEach-Object { $_.ToString() }) -join "`n"
        throw "gh $($Arguments -join ' ') failed (exit $LASTEXITCODE): $errText"
    }

    return ($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
}

function Get-PrSnapshot {
    $raw = Invoke-Gh -Arguments @(
        'pr', 'view', "$PrNumber",
        '--repo', $Repo,
        '--json', 'headRefOid,mergeable,mergeStateStatus,statusCheckRollup,reviews,commits,author,title,url,reviewRequests'
    )
    return ($raw | ConvertFrom-Json)
}

function Get-MergeSummary {
    param($Snapshot)

    $mergeable = if ($Snapshot.mergeable) { "$($Snapshot.mergeable)".ToUpperInvariant() } else { 'UNKNOWN' }
    $mergeStateStatus = if ($Snapshot.mergeStateStatus) { "$($Snapshot.mergeStateStatus)".ToUpperInvariant() } else { 'UNKNOWN' }
    $needsRebase = ($mergeStateStatus -eq 'BEHIND')
    $hasConflicts = ($mergeable -eq 'CONFLICTING' -or $mergeStateStatus -eq 'DIRTY')

    return [ordered]@{
        mergeable        = $mergeable
        mergeStateStatus = $mergeStateStatus
        needsRebase      = [bool]$needsRebase
        hasConflicts     = [bool]$hasConflicts
    }
}

function Get-PaginatedApiList {
    param([Parameter(Mandatory)][string]$Endpoint)

    $raw = Invoke-Gh -Arguments @('api', '--paginate', '--slurp', $Endpoint)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return @()
    }

    $parsed = $raw | ConvertFrom-Json
    $flat = @()
    foreach ($page in @($parsed)) {
        if ($page -is [System.Array]) {
            $flat += $page
        } elseif ($null -ne $page) {
            $flat += $page
        }
    }
    return @($flat)
}

function Get-NormalizedChecks {
    param($Rollup)

    $list = @()
    foreach ($item in @($Rollup)) {
        if ($null -eq $item) { continue }
        if ($item.__typename -eq 'StatusContext' -or ($item.PSObject.Properties['context'] -and -not $item.PSObject.Properties['name'])) {
            $state = "$($item.state)".ToUpperInvariant()
            $status = if ($state -in @('SUCCESS', 'FAILURE', 'ERROR')) { 'COMPLETED' } else { 'IN_PROGRESS' }
            $list += [PSCustomObject]@{
                name       = "$($item.context)"
                status     = $status
                conclusion = $state
                url        = $item.targetUrl
                workflow   = ''
            }
        } else {
            $list += [PSCustomObject]@{
                name       = "$($item.name)"
                status     = "$($item.status)".ToUpperInvariant()
                conclusion = if ($item.conclusion) { "$($item.conclusion)".ToUpperInvariant() } else { $null }
                url        = $item.detailsUrl
                workflow   = $item.workflowName
            }
        }
    }
    return @($list)
}

function Test-IsPrAgentCheck {
    param([string]$Name)
    return ($Name -match 'PR-Agent')
}

function Test-IsCodeRabbitCheck {
    param([string]$Name)
    return ($Name -match 'CodeRabbit')
}

function Test-IsGitHubActionsLogin {
    param([string]$Login)
    return ($Login -match '^github-actions(\[bot\])?$')
}

function Test-IsCodeRabbitLogin {
    param([string]$Login)
    return ($Login -match '^coderabbitai(\[bot\])?$')
}

function Test-IsRateLimitText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return ($Text -match '(?i)(rate\s*limit|quota|wait\s+.*?\s*minutes?|limit\s+exceeded|too\s+many\s+requests)')
}

function Test-IsCodeRabbitSkippedComment {
    param([string]$Body)
    if ([string]::IsNullOrWhiteSpace($Body)) { return $false }
    return ($Body -match 'skip review by coderabbit\.ai|## Review skipped')
}

function Parse-Timestamp {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $null
    }
    return [DateTimeOffset]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-HeadCommitTimestamp {
    param($Snapshot, [string]$HeadSha)

    $commit = @($Snapshot.commits) | Where-Object { $_.oid -eq $HeadSha } | Select-Object -Last 1
    if ($commit -and $commit.committedDate) {
        return (Parse-Timestamp -Value $commit.committedDate)
    }
    return $null
}

function Get-CiSummary {
    param($Checks)

    $ciChecks = @($Checks | Where-Object {
        -not (Test-IsPrAgentCheck -Name $_.name) -and
        -not (Test-IsCodeRabbitCheck -Name $_.name) -and
        -not ($_.status -eq 'COMPLETED' -and $_.conclusion -eq 'SKIPPED')
    })

    $pending = @($ciChecks | Where-Object { $_.status -ne 'COMPLETED' })
    $failed = @($ciChecks | Where-Object {
        $_.status -eq 'COMPLETED' -and $_.conclusion -notin @('SUCCESS', 'NEUTRAL', 'SKIPPED')
    })

    $status = if ($pending.Count -gt 0) {
        'CI_PENDING'
    } elseif ($failed.Count -gt 0) {
        'CI_FAILED'
    } else {
        'CI_GREEN'
    }

    return [ordered]@{
        status        = $status
        checks        = @($ciChecks)
        pendingChecks = @($pending)
        failedChecks  = @($failed)
    }
}

function Get-PrAgentStateJson {
    param([string]$Body)

    if ([string]::IsNullOrWhiteSpace($Body)) { return $null }
    $match = [regex]::Match($Body, '(?s)<!--\s*pr-agent-review-state:v1\s*(\{.*?\})\s*-->')
    if (-not $match.Success) { return $null }

    try {
        return ($match.Groups[1].Value | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-PrAgentSummary {
    param(
        $Snapshot,
        $Checks,
        $IssueComments,
        $InlineComments,
        [string]$HeadSha
    )

    $prAgentChecks = @($Checks | Where-Object { Test-IsPrAgentCheck -Name $_.name })
    $pendingChecks = @($prAgentChecks | Where-Object { $_.status -ne 'COMPLETED' })
    $primaryCheck = $prAgentChecks | Select-Object -Last 1

    $botComments = @($IssueComments | Where-Object {
        (Test-IsGitHubActionsLogin -Login $_.user.login) -and
        ($_.body -match 'pr-agent-review-state:v1|<!--\s*pr-agent:review:full\s*-->|PR Reviewer Guide')
    } | Sort-Object { Parse-Timestamp -Value $_.created_at })
    $latestComment = $botComments | Select-Object -Last 1

    $stateJson = if ($latestComment) { Get-PrAgentStateJson -Body $latestComment.body } else { $null }
    $stateHeadSha = if ($stateJson -and $stateJson.last_run) { "$($stateJson.last_run.head_sha)" } else { '' }
    $stateBoundToHead = ($stateHeadSha -eq $HeadSha)

    $activeFindings = @()
    if ($stateJson -and $stateJson.findings) {
        $activeFindings = @($stateJson.findings | Where-Object {
            $_.state -eq 'ACTIVE' -and (-not $_.last_seen_head_sha -or $_.last_seen_head_sha -eq $HeadSha)
        } | ForEach-Object {
            [ordered]@{
                findingId = $_.finding_id
                path      = $_.path
                lineStart = $_.line_start
                lineEnd   = $_.line_end
                body      = $_.body
                headSha   = $_.last_seen_head_sha
            }
        })
    }

    $botReviews = @($Snapshot.reviews | Where-Object {
        Test-IsGitHubActionsLogin -Login $_.author.login
    } | Sort-Object { Parse-Timestamp -Value $_.submittedAt })
    $latestReview = $botReviews | Select-Object -Last 1
    $headReview = @($botReviews | Where-Object { $_.commit -and $_.commit.oid -eq $HeadSha }) | Select-Object -Last 1

    $headInlineComments = @($InlineComments | Where-Object {
        (Test-IsGitHubActionsLogin -Login $_.user.login) -and
        ($_.commit_id -eq $HeadSha -or $_.original_commit_id -eq $HeadSha)
    })

    if (($pendingChecks.Count -gt 0) -or ($prAgentChecks.Count -eq 0 -and -not $stateBoundToHead -and -not $headReview)) {
        return [ordered]@{
            status             = 'PR_AGENT_PENDING'
            checkStatus        = if ($primaryCheck) { $primaryCheck.status } else { 'MISSING' }
            checkConclusion    = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
            latestReviewState  = if ($latestReview) { $latestReview.state } else { $null }
            reviewStateHeadSha = $stateHeadSha
            findings           = @($activeFindings)
        }
    }

    $failedCheck = $prAgentChecks | Where-Object {
        $_.status -eq 'COMPLETED' -and $_.conclusion -notin @('SUCCESS', 'NEUTRAL', 'SKIPPED')
    } | Select-Object -First 1

    if ($failedCheck -and -not $stateBoundToHead -and -not $headReview) {
        return [ordered]@{
            status             = 'PR_AGENT_CHANGES_REQUESTED'
            checkStatus        = $failedCheck.status
            checkConclusion    = $failedCheck.conclusion
            latestReviewState  = if ($latestReview) { $latestReview.state } else { $null }
            reviewStateHeadSha = $stateHeadSha
            findings           = @(
                [ordered]@{
                    findingId = 'pr-agent-check-failed'
                    path      = $null
                    lineStart = $null
                    lineEnd   = $null
                    body      = "PR-Agent check '$($failedCheck.name)' concluded with $($failedCheck.conclusion)."
                    headSha   = $HeadSha
                }
            )
        }
    }

    $changesRequested = $false
    $findings = @()

    if ($stateBoundToHead) {
        if ($activeFindings.Count -gt 0) {
            $changesRequested = $true
            $findings = @($activeFindings)
        } elseif ($headReview -and $headReview.state -eq 'CHANGES_REQUESTED') {
            $changesRequested = $true
            $findings = @([ordered]@{ findingId = 'review-verdict'; path = $null; lineStart = $null; lineEnd = $null; body = $headReview.body; headSha = $HeadSha })
        } elseif ($latestComment.body -match 'Require changes|Risk level</strong>:\s*(High|Critical)|🔴\s*\*?\*?Critical|🟠\s*\*?\*?Major') {
            $changesRequested = $true
            $findings = @([ordered]@{ findingId = 'summary-verdict'; path = $null; lineStart = $null; lineEnd = $null; body = 'PR-Agent review summary requested changes on HEAD.'; headSha = $HeadSha })
        }
    } elseif ($headReview) {
        if ($headReview.state -eq 'CHANGES_REQUESTED') {
            $changesRequested = $true
            $findings = @($headInlineComments | ForEach-Object {
                [ordered]@{ findingId = "$($_.id)"; path = $_.path; lineStart = $_.line; lineEnd = $_.line; body = $_.body; headSha = $HeadSha }
            })
            if ($findings.Count -eq 0) {
                $findings = @([ordered]@{ findingId = 'review-verdict'; path = $null; lineStart = $null; lineEnd = $null; body = $headReview.body; headSha = $HeadSha })
            }
        }
    } elseif ($latestReview) {
        if ($latestReview.state -eq 'CHANGES_REQUESTED') {
            $changesRequested = $true
            $findings = if ($activeFindings.Count -gt 0) { @($activeFindings) } else { @([ordered]@{ findingId = 'latest-review'; path = $null; lineStart = $null; lineEnd = $null; body = $latestReview.body; headSha = $HeadSha }) }
        }
    } else {
        return [ordered]@{
            status             = 'PR_AGENT_PENDING'
            checkStatus        = if ($primaryCheck) { $primaryCheck.status } else { 'UNKNOWN' }
            checkConclusion    = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
            latestReviewState  = $null
            reviewStateHeadSha = $stateHeadSha
            findings           = @()
        }
    }

    return [ordered]@{
        status             = if ($changesRequested) { 'PR_AGENT_CHANGES_REQUESTED' } else { 'PR_AGENT_GREEN' }
        checkStatus        = if ($primaryCheck) { $primaryCheck.status } else { $null }
        checkConclusion    = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
        latestReviewState  = if ($latestReview) { $latestReview.state } else { $null }
        reviewStateHeadSha = $stateHeadSha
        findings           = @($findings)
    }
}

function Get-CodeRabbitSummary {
    param(
        $Snapshot,
        $Checks,
        $IssueComments,
        $InlineComments,
        [string]$HeadSha
    )

    $crChecks = @($Checks | Where-Object { Test-IsCodeRabbitCheck -Name $_.name })
    $primaryCheck = $crChecks | Select-Object -Last 1
    $checkInProgress = (@($crChecks | Where-Object { $_.status -ne 'COMPLETED' }).Count -gt 0)

    $headCommitTime = Get-HeadCommitTimestamp -Snapshot $Snapshot -HeadSha $HeadSha
    $shortSha = if ($HeadSha.Length -ge 7) { $HeadSha.Substring(0, 7) } else { $HeadSha }

    $triggerComments = @($IssueComments | Where-Object {
        $_.body -match '(?i)@coderabbitai\s+review'
    } | Sort-Object { Parse-Timestamp -Value $_.created_at })
    $latestTrigger = $triggerComments | Select-Object -Last 1
    $latestTriggerTime = if ($latestTrigger) { Parse-Timestamp -Value $latestTrigger.created_at } else { $null }

    $hasTriggerForHead = ($null -ne $latestTriggerTime -and ($null -eq $headCommitTime -or $latestTriggerTime -ge $headCommitTime))
    $sinceTime = if ($hasTriggerForHead) {
        $latestTriggerTime
    } elseif ($null -ne $headCommitTime) {
        $headCommitTime
    } else {
        [DateTimeOffset]::MinValue
    }

    $crComments = @($IssueComments | Where-Object {
        Test-IsCodeRabbitLogin -Login $_.user.login
    } | Sort-Object { Parse-Timestamp -Value $_.updated_at })

    $recentCrComments = @($crComments | Where-Object {
        $created = Parse-Timestamp -Value $_.created_at
        $updated = Parse-Timestamp -Value $_.updated_at
        ($updated -ge $sinceTime) -or ($created -ge $sinceTime)
    })

    $rateLimitComment = $recentCrComments | Where-Object { Test-IsRateLimitText -Text $_.body } | Select-Object -Last 1

    $crReviews = @($Snapshot.reviews | Where-Object {
        Test-IsCodeRabbitLogin -Login $_.author.login
    } | Sort-Object { Parse-Timestamp -Value $_.submittedAt })
    $latestReview = $crReviews | Select-Object -Last 1

    $headReviews = @($crReviews | Where-Object {
        $_.commit -and $_.commit.oid -eq $HeadSha -and
        (( -not $hasTriggerForHead ) -or ((Parse-Timestamp -Value $_.submittedAt) -ge $sinceTime))
    })
    $headReview = $headReviews | Select-Object -Last 1

    $headInlineComments = @($InlineComments | Where-Object {
        (Test-IsCodeRabbitLogin -Login $_.user.login) -and
        ($_.commit_id -eq $HeadSha -or $_.original_commit_id -eq $HeadSha) -and
        (( -not $hasTriggerForHead ) -or ((Parse-Timestamp -Value $_.created_at) -ge $sinceTime))
    })

    $completedSummaryComment = $crComments | Where-Object {
        (-not (Test-IsCodeRabbitSkippedComment -Body $_.body)) -and
        (-not (Test-IsRateLimitText -Text $_.body)) -and
        (
            ($_.body -match [regex]::Escape($HeadSha)) -or
            ($_.body -match [regex]::Escape($shortSha)) -or
            ((Parse-Timestamp -Value $_.updated_at) -ge $sinceTime)
        )
    } | Select-Object -Last 1

    $latestSkippedComment = $recentCrComments | Where-Object {
        Test-IsCodeRabbitSkippedComment -Body $_.body
    } | Select-Object -Last 1

    $hasCompletedReviewForHead = (($null -ne $headReview) -or ($null -ne $completedSummaryComment -and -not $checkInProgress))

    if ($rateLimitComment -and -not $headReview) {
        return [ordered]@{
            status                    = 'CODERABBIT_RATE_LIMITED'
            checkStatus               = if ($primaryCheck) { $primaryCheck.status } else { $null }
            checkConclusion           = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
            latestReviewState         = if ($latestReview) { $latestReview.state } else { $null }
            reviewedHeadSha           = if ($headReview) { $HeadSha } else { $null }
            hasCompletedReviewForHead = $false
            message                   = 'CodeRabbit rate limit or quota message detected.'
            findings                  = @()
        }
    }

    if ($checkInProgress) {
        return [ordered]@{
            status                    = 'CODERABBIT_PENDING'
            checkStatus               = $primaryCheck.status
            checkConclusion           = $primaryCheck.conclusion
            latestReviewState         = if ($latestReview) { $latestReview.state } else { $null }
            reviewedHeadSha           = if ($headReview) { $HeadSha } else { $null }
            hasCompletedReviewForHead = $false
            findings                  = @()
        }
    }

    if ($headReview -or ($completedSummaryComment -and ($primaryCheck -and $primaryCheck.conclusion -notin @($null, 'SKIPPED')))) {
        $findings = @($headInlineComments | ForEach-Object {
            [ordered]@{
                id      = $_.id
                path    = $_.path
                line    = $_.line
                url     = $_.html_url
                body    = $_.body
                headSha = $HeadSha
            }
        })

        $isChangesRequested = (($headReview -and $headReview.state -eq 'CHANGES_REQUESTED') -or ($findings.Count -gt 0))
        if ($isChangesRequested -and $findings.Count -eq 0 -and $headReview) {
            $findings = @([ordered]@{
                id      = $headReview.id
                path    = $null
                line    = $null
                url     = $Snapshot.url
                body    = $headReview.body
                headSha = $HeadSha
            })
        }

        return [ordered]@{
            status                    = if ($isChangesRequested) { 'CODERABBIT_CHANGES_REQUESTED' } else { 'CODERABBIT_GREEN' }
            checkStatus               = if ($primaryCheck) { $primaryCheck.status } else { $null }
            checkConclusion           = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
            latestReviewState         = if ($headReview) { $headReview.state } elseif ($latestReview) { $latestReview.state } else { $null }
            reviewedHeadSha           = $HeadSha
            hasCompletedReviewForHead = $true
            findings                  = @($findings)
        }
    }

    if ($hasTriggerForHead) {
        return [ordered]@{
            status                    = 'CODERABBIT_PENDING'
            checkStatus               = if ($primaryCheck) { $primaryCheck.status } else { $null }
            checkConclusion           = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
            latestReviewState         = if ($latestReview) { $latestReview.state } else { $null }
            reviewedHeadSha           = $null
            hasCompletedReviewForHead = $false
            findings                  = @()
        }
    }

    $idleStatus = if ($latestSkippedComment -or ($primaryCheck -and $primaryCheck.conclusion -eq 'SKIPPED')) {
        'CODERABBIT_SKIPPED'
    } else {
        'CODERABBIT_NOT_RUN'
    }

    return [ordered]@{
        status                    = $idleStatus
        checkStatus               = if ($primaryCheck) { $primaryCheck.status } else { $null }
        checkConclusion           = if ($primaryCheck) { $primaryCheck.conclusion } else { $null }
        latestReviewState         = if ($latestReview) { $latestReview.state } else { $null }
        reviewedHeadSha           = $null
        hasCompletedReviewForHead = $false
        findings                  = @()
    }
}

function Invoke-WaitLoop {
    param(
        [Parameter(Mandatory)][scriptblock]$Evaluate,
        [Parameter(Mandatory)][string]$TimeoutStatus
    )

    $deadline = [DateTimeOffset]::UtcNow.AddMinutes($MaxWaitMinutes)
    $pollCount = 0

    while ($true) {
        $pollCount++
        $result = & $Evaluate $pollCount

        if ($result.done) {
            return $result.payload
        }

        if ([DateTimeOffset]::UtcNow -ge $deadline) {
            $payload = $result.payload
            $payload.status = $TimeoutStatus
            return $payload
        }

        $remainingSeconds = [int][Math]::Ceiling(($deadline - [DateTimeOffset]::UtcNow).TotalSeconds)
        $sleepSeconds = [Math]::Max(1, [Math]::Min($PollSeconds, $remainingSeconds))
        Start-Sleep -Seconds $sleepSeconds
    }
}

switch ($Action) {
    'status' {
        $snapshot = Get-PrSnapshot
        $headSha = $snapshot.headRefOid
        $checks = Get-NormalizedChecks -Rollup $snapshot.statusCheckRollup
        $issueComments = Get-PaginatedApiList -Endpoint "repos/$Repo/issues/$PrNumber/comments"
        $inlineComments = Get-PaginatedApiList -Endpoint "repos/$Repo/pulls/$PrNumber/comments"

        $ci = Get-CiSummary -Checks $checks
        $merge = Get-MergeSummary -Snapshot $snapshot
        $prAgent = Get-PrAgentSummary -Snapshot $snapshot -Checks $checks -IssueComments $issueComments -InlineComments $inlineComments -HeadSha $headSha
        $codeRabbit = Get-CodeRabbitSummary -Snapshot $snapshot -Checks $checks -IssueComments $issueComments -InlineComments $inlineComments -HeadSha $headSha

        $out = [ordered]@{
            repo             = $Repo
            prNumber         = $PrNumber
            title            = $snapshot.title
            url              = $snapshot.url
            author           = if ($snapshot.author) { $snapshot.author.login } else { $null }
            leadUser         = $LeadUser
            headRefOid       = $headSha
            mergeable        = $merge.mergeable
            mergeStateStatus = $merge.mergeStateStatus
            needsRebase      = $merge.needsRebase
            hasConflicts     = $merge.hasConflicts
            ci               = $ci
            prAgent          = $prAgent
            codeRabbit       = $codeRabbit
        }
        $out | ConvertTo-Json -Depth 10
    }

    'check-merge' {
        $snapshot = Get-PrSnapshot
        $merge = Get-MergeSummary -Snapshot $snapshot
        if ($merge.mergeable -eq 'UNKNOWN') {
            Start-Sleep -Seconds 3
            $snapshot = Get-PrSnapshot
            $merge = Get-MergeSummary -Snapshot $snapshot
        }

        $mergeStatus = if ($merge.hasConflicts) {
            'MERGE_CONFLICT'
        } elseif ($merge.needsRebase) {
            'NEEDS_REBASE'
        } elseif ($merge.mergeable -eq 'UNKNOWN') {
            'MERGE_UNKNOWN'
        } else {
            'MERGE_READY'
        }

        [ordered]@{
            status           = $mergeStatus
            headSha          = $snapshot.headRefOid
            mergeable        = $merge.mergeable
            mergeStateStatus = $merge.mergeStateStatus
            needsRebase      = $merge.needsRebase
            hasConflicts     = $merge.hasConflicts
        } | ConvertTo-Json -Depth 10
    }

    'wait-ci' {
        $result = Invoke-WaitLoop -TimeoutStatus 'TIMEOUT' -Evaluate {
            param($pollCount)
            $snapshot = Get-PrSnapshot
            $headSha = $snapshot.headRefOid
            $merge = Get-MergeSummary -Snapshot $snapshot

            if ($merge.hasConflicts) {
                return @{
                    done    = $true
                    payload = [ordered]@{
                        status           = 'MERGE_CONFLICT'
                        headSha          = $headSha
                        mergeable        = $merge.mergeable
                        mergeStateStatus = $merge.mergeStateStatus
                    }
                }
            }

            $checks = Get-NormalizedChecks -Rollup $snapshot.statusCheckRollup
            $ci = Get-CiSummary -Checks $checks

            # Brief grace period if zero checks have registered yet immediately after a push
            if ($pollCount -eq 1 -and @($checks).Count -eq 0) {
                return @{
                    done    = $false
                    payload = [ordered]@{
                        status           = 'CI_PENDING'
                        headSha          = $headSha
                        failedChecks     = @()
                        needsRebase      = $merge.needsRebase
                        mergeable        = $merge.mergeable
                        mergeStateStatus = $merge.mergeStateStatus
                    }
                }
            }

            $done = ($ci.status -ne 'CI_PENDING')
            return @{
                done    = $done
                payload = [ordered]@{
                    status           = $ci.status
                    headSha          = $headSha
                    failedChecks     = @($ci.failedChecks)
                    needsRebase      = $merge.needsRebase
                    mergeable        = $merge.mergeable
                    mergeStateStatus = $merge.mergeStateStatus
                }
            }
        }
        $result | ConvertTo-Json -Depth 10
    }

    'wait-pr-agent' {
        $result = Invoke-WaitLoop -TimeoutStatus 'TIMEOUT' -Evaluate {
            param($pollCount)
            $snapshot = Get-PrSnapshot
            $headSha = $snapshot.headRefOid
            $checks = Get-NormalizedChecks -Rollup $snapshot.statusCheckRollup
            $issueComments = Get-PaginatedApiList -Endpoint "repos/$Repo/issues/$PrNumber/comments"
            $inlineComments = Get-PaginatedApiList -Endpoint "repos/$Repo/pulls/$PrNumber/comments"

            $prAgent = Get-PrAgentSummary -Snapshot $snapshot -Checks $checks -IssueComments $issueComments -InlineComments $inlineComments -HeadSha $headSha
            $done = ($prAgent.status -ne 'PR_AGENT_PENDING')

            return @{
                done    = $done
                payload = [ordered]@{
                    status   = $prAgent.status
                    headSha  = $headSha
                    findings = @($prAgent.findings)
                }
            }
        }
        $result | ConvertTo-Json -Depth 10
    }

    'trigger-coderabbit' {
        $snapshot = Get-PrSnapshot
        $headSha = $snapshot.headRefOid
        $checks = Get-NormalizedChecks -Rollup $snapshot.statusCheckRollup
        $issueComments = Get-PaginatedApiList -Endpoint "repos/$Repo/issues/$PrNumber/comments"
        $inlineComments = Get-PaginatedApiList -Endpoint "repos/$Repo/pulls/$PrNumber/comments"

        $cr = Get-CodeRabbitSummary -Snapshot $snapshot -Checks $checks -IssueComments $issueComments -InlineComments $inlineComments -HeadSha $headSha

        if ($cr.hasCompletedReviewForHead) {
            [ordered]@{
                status           = 'ALREADY_REVIEWED'
                triggered        = $false
                headSha          = $headSha
                codeRabbitStatus = $cr.status
            } | ConvertTo-Json -Depth 10
            return
        }

        if ($cr.status -eq 'CODERABBIT_PENDING') {
            [ordered]@{
                status           = 'ALREADY_IN_PROGRESS'
                triggered        = $false
                headSha          = $headSha
                codeRabbitStatus = $cr.status
            } | ConvertTo-Json -Depth 10
            return
        }

        $null = Invoke-Gh -Arguments @('pr', 'comment', "$PrNumber", '--repo', $Repo, '--body', '@coderabbitai review')
        [ordered]@{
            status    = 'TRIGGERED'
            triggered = $true
            headSha   = $headSha
        } | ConvertTo-Json -Depth 10
    }

    'wait-coderabbit' {
        $result = Invoke-WaitLoop -TimeoutStatus 'TIMEOUT' -Evaluate {
            param($pollCount)
            $snapshot = Get-PrSnapshot
            $headSha = $snapshot.headRefOid
            $checks = Get-NormalizedChecks -Rollup $snapshot.statusCheckRollup
            $issueComments = Get-PaginatedApiList -Endpoint "repos/$Repo/issues/$PrNumber/comments"
            $inlineComments = Get-PaginatedApiList -Endpoint "repos/$Repo/pulls/$PrNumber/comments"

            $cr = Get-CodeRabbitSummary -Snapshot $snapshot -Checks $checks -IssueComments $issueComments -InlineComments $inlineComments -HeadSha $headSha
            $done = ($cr.status -in @('CODERABBIT_GREEN', 'CODERABBIT_CHANGES_REQUESTED', 'CODERABBIT_RATE_LIMITED'))

            return @{
                done    = $done
                payload = [ordered]@{
                    status   = $cr.status
                    headSha  = $headSha
                    findings = @($cr.findings)
                }
            }
        }
        $result | ConvertTo-Json -Depth 10
    }
}
