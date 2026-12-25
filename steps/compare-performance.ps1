param (
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$OrgName,
    [Parameter(Mandatory)]$AllOptions,
    [string]$Branch = "main",
    [switch]$Publish,
    # The branch the graphs are pushed to. Empty chooses from $Branch, as
    # below. The nightly performance run on rc names gh-images, because the
    # documentation's benchmarks page reads the graphs from there.
    [string]$ImagesBranch = "",
    # Where a second measurement is, taken on another runner after a figure of
    # the first was outside its limits. The better of the two is compared.
    [string]$AgainDir = "again",
    # Only names the configurations to measure again, as 'again' in this file,
    # and never fails because of a figure.
    [string]$FindOnly = "",
    [bool]$DryRun = $false
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
$ProgressPreference = "SilentlyContinue" # Disable progress bars

Set-StrictMode -Version 1.0

function Get-Artifact-Result {
    param (
        [Parameter(Mandatory)]$Artifact,
        [Parameter(Mandatory)][string]$Name
    )
    $result = $null
    try {
        Invoke-WebRequest -Uri $Artifact.archive_download_url -Headers @{"Authorization" = "Bearer $($env:GITHUB_TOKEN)"} -Outfile "$($Artifact.id).zip"
        Expand-Archive -Path "$($Artifact.id).zip" -DestinationPath $Artifact.id -Force
        $resultsFile = "$($Artifact.id)/results_$Name.json"
        if (Test-Path $resultsFile) {
            $result = Get-Content $resultsFile | ConvertFrom-Json -AsHashtable
            $result.Artifact = $Artifact
        }
    } catch {
        Write-Warning "Can't get artifact[$($Artifact.id)] result: $_"
    }
    return $result
}

# Every metric is a rate or a time, so anything but a finite number above zero
# is a broken measurement and not a result.
function Test-UsableFigure {
    param($Figure)
    $isNumber = $Figure -is [int] -or $Figure -is [long] -or
        $Figure -is [double] -or $Figure -is [decimal]
    return $isNumber -and [double]::IsFinite($Figure) -and $Figure -gt 0
}

# Rewrites a results file without its unusable figures and returns what it left
# out. The workflow uploads this file as history however this script ends.
function Remove-UnusableFigures {
    param([Parameter(Mandatory)][string]$Path)
    $kept = Get-Content $Path | ConvertFrom-Json -AsHashtable
    $dropped = foreach ($section in 'HigherIsBetter', 'LowerIsBetter') {
        foreach ($metric in [string[]]$kept[$section].Keys) {
            $figure = $kept[$section][$metric]
            if (-not (Test-UsableFigure $figure)) {
                Write-Host "::error::'$section.$metric' in '$Path' is '$figure', which is not a number above zero. It is left out of the graph and the history."
                [void] $kept[$section].Remove($metric)
                "$Path $section.$metric"
            }
        }
    }
    if ($dropped) {
        $kept | ConvertTo-Json -Depth 100 | Set-Content $Path
    }
    return $dropped
}

# Keeps the better figure of two measurements. A slow runner makes a figure
# worse and never better, so a slowdown in the code is in both.
function Merge-SecondMeasurement {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$AgainPath
    )
    $first = Get-Content $Path | ConvertFrom-Json -AsHashtable
    $second = Get-Content $AgainPath | ConvertFrom-Json -AsHashtable
    foreach ($section in 'HigherIsBetter', 'LowerIsBetter') {
        foreach ($metric in [string[]]$first[$section].Keys) {
            $one, $two = $first[$section][$metric], $second[$section]?[$metric]
            if (-not (Test-UsableFigure $one) -or -not (Test-UsableFigure $two)) {
                continue
            }
            $better = $section -eq 'HigherIsBetter' ? [Math]::Max($one, $two) : [Math]::Min($one, $two)
            Write-Host "'$metric' in '$Path' was $one, and $two on another runner. Comparing $better."
            $first[$section][$metric] = $better
        }
    }
    $first | ConvertTo-Json -Depth 100 | Set-Content $Path
}

# Gets the dates and figures to plot, leaving out any run with no usable figure.
function Get-UsableFigures {
    param(
        [Parameter(Mandatory)]$Results,
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][string]$Metric
    )
    $dates = [System.Collections.Generic.List[double]]::new()
    $values = [System.Collections.Generic.List[double]]::new()
    foreach ($result in $Results) {
        $figure = $result[$Section][$Metric]
        if (Test-UsableFigure $figure) {
            $dates.Add($result.Artifact.created_at.ToOADate())
            $values.Add($figure)
        } elseif ($null -ne $figure) {
            Write-Warning "Dropped '$Metric' figure '$figure' from the run of $($result.Artifact.created_at), as it is not a number above zero"
        }
    }
    return @{ Dates = $dates.ToArray(); Values = $values.ToArray() }
}

function Generate-PerformanceResults {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][double[]]$Dates,
        [Parameter(Mandatory)][AllowEmptyCollection()][double[]]$Values,
        [string]$Name,
        [string]$MetricName,
        # The current figure was dropped, so the last value is a historic one.
        [switch]$NoCurrentFigure,
        [switch]$HigherIsBetter,
        [switch]$NoGraph
    )

    $hasFigures = $Values.Count -gt 0
    if ($hasFigures) {
        # A figure fails when it is worse than the worst of the earlier ones by
        # more than a quarter. Runners differ in speed, and the worst figure is
        # the slowest runner seen. The current figure takes no part in the
        # limits, because a very low one would widen them.
        $earlier = @($NoCurrentFigure -or $Values.Count -eq 1 ? $Values : $Values[0..($Values.Count - 2)])
        $range = $earlier | Measure-Object -Minimum -Maximum
        $lowerBound = $range.Minimum * 0.75
        $higherBound = $range.Maximum / 0.75

        Write-Host "Average: $(($Values | Measure-Object -Average).Average)"
        Write-Host "Earlier figures: from $($range.Minimum) to $($range.Maximum)"
        Write-Host "Acceptable values: $($HigherIsBetter ? ">$lowerBound" : "<$higherBound")"
    } else {
        Write-Warning "There are no usable figures for '$MetricName' for '$Name'"
    }

    if (-not $NoCurrentFigure) {
        $currentResult = $Values[-1]
        Write-Host "Current result: $currentResult"
    }

    if ($Publish -and -not $NoGraph) {
        Write-Host "Generating graph..."

        $plot = [ScottPlot.Plot]::new()
        [void] $plot.ShowLegend([ScottPlot.Alignment]::UpperLeft)
        [void] $plot.Title("Config: '$Name'")
        [void] $plot.XLabel("Date of Performance Test")
        [void] $plot.YLabel($MetricName)
        [void] $plot.Axes.Margins(0.2, 0.5)
        [void] $plot.Axes.DateTimeTicksBottom()

        if ($hasFigures) {
            [void] $plot.Add.VerticalSpan($lowerBound, $higherBound) # Acceptable variation

            # Circle around current performance figure
            if (-not $NoCurrentFigure) {
                $current = $plot.Add.Marker($Dates[-1], $Values[-1], [ScottPlot.MarkerShape]::OpenCircle, 15)
                $current.LegendText = "current"
            }

            # Historic figures
            $historic = $plot.Add.Scatter($Dates, $Values)
            $historic.MarkerShape = [ScottPlot.MarkerShape]::FilledCircle
            $historic.MarkerSize = 5
            $historic.LegendText = "historic"

            # The margin would otherwise carry the axis below zero
            [void] $plot.Axes.AutoScale()
            $limits = $plot.Axes.GetLimits()
            if ($limits.Bottom -lt 0) {
                [void] $plot.Axes.SetLimitsY(0, $limits.Top)
            }
        } else {
            # An empty graph, because the documentation embeds this file and the
            # images branch only holds what is drawn tonight
            $now = (Get-Date).ToOADate()
            [void] $plot.Axes.SetLimits($now - 1, $now + 1, 0, 1)
        }

        # Write to the output image
        $plot.Font.Set([ScottPlot.Fonts]::Monospace)
        Write-Host "Default font: $([ScottPlot.Fonts]::Monospace)"

        # A long metric name, such as one that starts with its product's name,
        # would run off the image, so its label is made smaller until it fits
        $width, $height = 400, 300
        $yLabel = $plot.Axes.Left.Label
        while ($yLabel.FontSize -gt 8 -and $yLabel.Measure().Width -gt $height - 20) {
            $yLabel.FontSize--
        }
        Write-Host "Y label size: $($yLabel.FontSize)"

        $plot.SavePng("$RepoName/perf-graph-$Name-$MetricName-latest.png", $width, $height)

        $limits = $plot.Axes.GetLimits()
        Write-Host "Y axis: from $($limits.Bottom) to $($limits.Top)"
    } else {
        Write-Host "Not publishing graphs, skipping graph generation"
    }

    # Write out the summary for GitHub actions
    if ($env:CI -and -not $NoGraph -and -not $FindOnly) {
        Write-Output "## Performance Figures - $Name - $MetricName" >> $env:GITHUB_STEP_SUMMARY

        # TODO: Embedded ASCII graph
        
        Write-Output "| Date | $MetricName |" >> $env:GITHUB_STEP_SUMMARY
        Write-Output "| --- | --- |" >> $env:GITHUB_STEP_SUMMARY
        for ($i=0; $i -lt $Dates.Length; ++$i) {
            Write-Output "| $([DateTime]::FromOADate($Dates[$i])) | $($Values[$i]) |" >> $env:GITHUB_STEP_SUMMARY
        }
    }

    if ($NoCurrentFigure) {
        Write-Warning "There is no usable current figure for '$MetricName' for '$Name', so it was not checked"
        return
    }

    # Check if current result is within acceptable bounds
    $Passed = $False
    if ($HigherIsBetter) {
        Write-Output "Checking '$currentResult' > '$LowerBound'"
        $Passed = $currentResult -ge $lowerBound
    } else {
        Write-Output "Checking '$currentResult' < '$HigherBound'"
        $Passed = $currentResult -le $higherBound
    }
    if (-not $Passed) {
        Write-Warning "The performance of '$MetricName' is outside of the acceptable limits for '$Name'"
        if ($Values.Count -lt 10) {
            Write-Warning "There are only '$($Values.Count - 1)' historic results, so this will not be considered a failure"
        } else {
            # Failed at the end, so the other graphs and the push still happen.
            $once = (Test-Path "$AgainDir/results_$Name.json") ? '' : ' (measured once, as there is no second figure)'
            $script:outsideLimits += "$Name $MetricName$once"
            $script:measureAgain += $Name
        }
    }
}

# The figures outside the acceptable limits, and the configurations whose
# graphs have stopped updating, which fail the step at the end.
$outsideLimits = @()
$measureAgain = @()
$stoppedGraphs = @()

# Done first, so that no failure below can leave a broken figure in the files
# uploaded as history. The figures read here still include them, because a metric
# with a dropped figure must keep its graph.
$currentResults = @{}
$droppedFigures = @()
foreach ($options in $AllOptions) {
    $currentResultsPath = "results_$($options.Name).json"
    if ($options.RunPerformance -and (Test-Path $currentResultsPath)) {
        if (-not $FindOnly -and (Test-Path "$AgainDir/$currentResultsPath")) {
            Merge-SecondMeasurement -Path $currentResultsPath -AgainPath "$AgainDir/$currentResultsPath"
        }
        $currentResults[$options.Name] = Get-Content $currentResultsPath | ConvertFrom-Json -AsHashtable
        if (-not $FindOnly) {
            $droppedFigures += @(Remove-UnusableFigures -Path $currentResultsPath)
        }
    }
}

$plotTmp = [System.IO.Path]::GetTempPath() + "plot." + (New-Guid)
New-Item -ItemType directory -Force -Path $plotTmp
try {
    if ($Publish) {
        Write-Host "Installing ScottPlot..."
        dotnet new classlib -o $plotTmp
        dotnet add $plotTmp package ScottPlot --version 5.0.55
        dotnet publish $plotTmp --output $plotTmp/scottplot
        $arch = [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString().ToLower()
        $skia = `
            $IsLinux   ? "linux-$arch/native/libSkiaSharp.so" :
            $IsWindows ? "win-$arch/native/libSkiaSharp.dll"  :
            $IsMacOS   ? "osx/native/libSkiaSharp.dylib"      :
            (Write-Error "Unsupported OS")
        New-Item -ItemType SymbolicLink -Force -Target "$plotTmp/scottplot/runtimes/$skia" -Path "$plotTmp/scottplot/$(Split-Path -Leaf $skia)"
        Add-Type -Path $plotTmp/scottplot/ScottPlot.dll

        # gh-images is used for main for compatibility, other branches use
        # perf-images/ prefix instead of gh-images/ to avoid collisions with
        # the gh-images branch
        $imagesBranch = $ImagesBranch ? $ImagesBranch :
            $Branch -ceq 'main' ? 'gh-images' : "perf-images/$Branch"
        Write-Host "(Re)creating $imagesBranch branch..."
        git -C $RepoName update-ref -d refs/heads/$imagesBranch # delete local $imagesBranch if exists
        git -C $RepoName switch --orphan $imagesBranch
        git -C $RepoName rm -rf --ignore-unmatch .
    } else {
        Write-Host "Not publishing graphs"
    }

    Write-Host "Getting artifacts..."
    $artifactName = "publish_performance_results@$($Branch -replace '[":<>|*?/\\\r\n]', '-')"
    $artifacts = $(gh api -X GET -f per_page=9 -f "name=$artifactName" /repos/$OrgName/$RepoName/actions/artifacts | ConvertFrom-Json).artifacts

    foreach ($options in $AllOptions) {
        if (-not $Options.RunPerformance) {
            continue
        }
        Write-Host "Running for '$($options.Name)'"

        # Get the artifact for the current run
        $currentResultsPath = "results_$($options.Name).json"
        if (!(Test-Path $currentResultsPath)) {
            # Earlier results mean this configuration's graph has stopped updating.
            # Without any, the configuration has no graph to keep up to date.
            [System.Collections.ArrayList]$history = @()
            $artifacts | Sort-Object -Property created_at | ForEach-Object {if ($result = Get-Artifact-Result -Artifact $_ -Name $options.Name) {[void]$history.Add($result)}}
            if ($history.Count -gt 0) {
                $stoppedGraphs += $options.Name
                # The images branch holds only what is drawn tonight, so the
                # graph is drawn from the history alone, rather than leaving the
                # documentation with a missing image.
                $higherIsBetterHistory = $history.Where({$null -ne $_.HigherIsBetter})
                # The metrics of the latest run, as tonight would have drawn,
                # so the graph of a metric since removed does not come back.
                $metrics = @($higherIsBetterHistory | Select-Object -Last 1 | ForEach-Object { $_.HigherIsBetter.Keys })
                foreach ($metric in $metrics) {
                    Write-Host "Drawing '$metric' (HigherIsBetter) from the history alone"
                    $figures = Get-UsableFigures -Results $higherIsBetterHistory -Section HigherIsBetter -Metric $metric
                    Generate-PerformanceResults -Name $options.Name -MetricName $metric -Dates $figures.Dates -Values $figures.Values -NoCurrentFigure -HigherIsBetter
                }
            }
            Write-Output "::warning::The file '$currentResultsPath' did not exist, so '$($options.Name)' was not compared"
            continue
        }
        # Get the result for the current artifact
        $currentResult = $currentResults[$options.Name]
        $currentResult.Artifact = @{created_at = Get-Date}

        # Get the historic performance results from the artifacts
        [System.Collections.ArrayList]$results = @()
        $artifacts | Sort-Object -Property created_at | ForEach-Object {if ($result = Get-Artifact-Result -Artifact $_ -Name $Options.Name) {[void]$results.Add($result)}}
        [void]$results.Add($currentResult)
        Write-Host "Number of results: $($results.Count)"

        # Generate the performance results for all metrics
        $higherIsBetterResults = $results.Where({$null -ne $_.HigherIsBetter})
        foreach ($metric in $currentResult.HigherIsBetter.Keys) {
            Write-Host "Checking '$metric' (HigherIsBetter)"
            $figures = Get-UsableFigures -Results $higherIsBetterResults -Section HigherIsBetter -Metric $metric
            $noCurrentFigure = -not (Test-UsableFigure $currentResult.HigherIsBetter[$metric])
            Generate-PerformanceResults -Name $Options.Name -MetricName $metric -Dates $figures.Dates -Values $figures.Values -NoCurrentFigure:$noCurrentFigure -HigherIsBetter
        }
        # Most of these are a rate above turned over. Some have no rate, such as
        # the time sharing usage adds in Java, so all are checked. No graph is
        # drawn, because the documentation shows the rates.
        $lowerIsBetterResults = $results.Where({$null -ne $_.LowerIsBetter})
        foreach ($metric in $currentResult.LowerIsBetter.Keys) {
            Write-Host "Checking '$metric' (LowerIsBetter)"
            $figures = Get-UsableFigures -Results $lowerIsBetterResults -Section LowerIsBetter -Metric $metric
            $noCurrentFigure = -not (Test-UsableFigure $currentResult.LowerIsBetter[$metric])
            Generate-PerformanceResults -Name $Options.Name -MetricName $metric -Dates $figures.Dates -Values $figures.Values -NoCurrentFigure:$noCurrentFigure -NoGraph
        }
    }

    if ($Publish -and (Test-Path "$RepoName/perf-graph-*-latest.png")) {
        # Commit the images, and change back to the original branch
        git -C $RepoName add '*.png'
        git -C $RepoName status
        git -C $RepoName commit -m "Add performance graphs"
        if ($DryRun) {
            Write-Host "Dry run, not pushing graphs."
        } else {
            git -C $RepoName push --force origin HEAD
        }
    }

} finally {
    # Fails on Windows :(
    # Remove-Item -Recurse -Force $plotTmp
    Write-Host "Please remove '$plotTmp' manually 🙂"
}

if ($FindOnly) {
    $again = @($AllOptions | Where-Object { $_.Name -in $measureAgain })
    Write-Host "To measure again on another runner: $($again.Count -gt 0 ? ($again.Name -join ', ') : 'none')"
    "again=$(ConvertTo-Json -Compress -Depth 100 -InputObject $again)" | Out-File $FindOnly -Append
    exit 0
}

# Last, so that one broken figure, one outside its limits, or one graph that
# has stopped, costs neither the other graphs nor the push, and every reason
# is reported. No release depends on this exit code.
if ($stoppedGraphs.Count -gt 0) {
    Write-Host "Failing, because there are no results for '$($stoppedGraphs -join "', '")' although earlier runs produced them, so the graphs have stopped updating"
}
if ($outsideLimits.Count -gt 0) {
    Write-Host "Failing, because these figures are outside the acceptable limits: $($outsideLimits -join ', ')"
}
if ($droppedFigures.Count -gt 0) {
    Write-Host "Failing, because these figures were dropped: $($droppedFigures -join ', ')"
}
if ($stoppedGraphs.Count -gt 0 -or $outsideLimits.Count -gt 0 -or $droppedFigures.Count -gt 0) {
    exit 1
}
