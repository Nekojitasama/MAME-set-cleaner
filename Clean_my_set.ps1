param(
    [string]$RepertoireRomsMAME,
    [ValidateSet('1','2','3')]
    [string]$MenuChoice
)

# Variables de configuration
if (-not $PSBoundParameters.ContainsKey('RepertoireRomsMAME') -or [string]::IsNullOrWhiteSpace($RepertoireRomsMAME)) {
    $RepertoireRomsMAME = Read-Host 'Entrez le chemin du dossier contenant les ROMs MAME à nettoyer'
}

$ListeRomsSelectionneesAvantSuppression = @(
    'nom_rom1.zip'
    'nom_rom2.zip'
)

$MenuChoiceFromParam = if ($PSBoundParameters.ContainsKey('MenuChoice')) { $MenuChoice } else { $null }

function Get-LatestDatArchive {
    param(
        [Parameter(Mandatory)]
        [string]$IndexUrl
    )

    $page = Invoke-WebRequest -Uri $IndexUrl -UseBasicParsing
    $archives = $page.Links |
        Where-Object { $_.href -match 'MAME_Dats_[0-9]+\.7z' } |
        ForEach-Object {
            $href = [System.Net.WebUtility]::HtmlDecode($_.href)
            if ($href -match 'MAME_Dats_([0-9]+)\.7z') {
                [PSCustomObject]@{
                    Href = $href
                    Name = "MAME_Dats_$($Matches[1]).7z"
                    NumericVersion = [int]$Matches[1]
                }
            }
        } |
        Sort-Object NumericVersion -Descending |
        Select-Object -First 1

    if (-not $archives) {
        throw "Aucun fichier DAT 7z valide trouvé sur $IndexUrl"
    }

    return $archives
}

function Download-CategoryZip {
    param(
        [Parameter(Mandatory)]
        [int]$NumericVersion,
        [Parameter()]
        [string]$DestinationFolder = $env:TEMP
    )

    if ([string]::IsNullOrWhiteSpace($DestinationFolder)) {
        $DestinationFolder = [System.IO.Path]::GetTempPath()
    }

    $zipName = "pS_category_$NumericVersion.zip"
    $destinationPath = Join-Path -Path $DestinationFolder -ChildPath $zipName
    $downloadUrl = "https://www.progettosnaps.net/support/packs/$zipName"

    Invoke-WebRequest -Uri $downloadUrl -OutFile $destinationPath -UseBasicParsing
    return $destinationPath
}

function Extract-ZipArchive {
    param(
        [Parameter(Mandatory)]
        [string]$ZipPath,
        [Parameter(Mandatory)]
        [string]$ExtractFolder
    )

    if (-not (Test-Path -Path $ExtractFolder)) {
        New-Item -Path $ExtractFolder -ItemType Directory | Out-Null
    }

    Expand-Archive -Path $ZipPath -DestinationPath $ExtractFolder -Force
    return $ExtractFolder
}

function Get-CategoryIniFilePath {
    param(
        [Parameter(Mandatory)]
        [string]$ExtractRoot
    )

    $folderDir = Join-Path -Path $ExtractRoot -ChildPath 'folders'
    if (-not (Test-Path -Path $folderDir)) {
        throw "Répertoire folders introuvable dans $ExtractRoot"
    }

    $iniPath = Join-Path -Path $folderDir -ChildPath 'category.ini'
    if (-not (Test-Path -Path $iniPath)) {
        throw "Fichier category.ini introuvable dans $folderDir"
    }

    return $iniPath
}

function Get-CasinoCardsFromCategoryIni {
    param(
        [Parameter(Mandatory)]
        [string]$CategoryIniPath
    )

    $games = @()
    $sections = @()
    $currentSection = $null

    Get-Content -Path $CategoryIniPath | ForEach-Object {
        $line = $_.Trim()
        if ($line -match '^[;#]' -or $line -eq '') {
            return
        }

        if ($line -match '^\[(.+)\]$') {
            $currentSection = $Matches[1].Trim()
            return
        }

        if ($currentSection -eq 'Casino / Cards' -or $currentSection -imatch '^Gambling') {
            if (-not ($sections -contains $currentSection)) {
                $sections += $currentSection
            }

            if ($line -match '^([^=]+)=(.*)$') {
                $key = $Matches[1].Trim()
                $value = $Matches[2].Trim()
                if ($key -match '^[0-9]+$' -and $value -ne '') {
                    $games += $value
                } elseif ($key -match 'name|title|jeu|game' -and $value -ne '') {
                    $games += $value
                } else {
                    $games += $key
                }
            } else {
                $games += $line
            }
        }
    }

    return [PSCustomObject]@{
        Games = $games | Select-Object -Unique
        Sections = $sections | Sort-Object -Unique
    }
}

function Get-RomItemsToDelete {
    param(
        [Parameter(Mandatory)]
        [string]$RomRoot,
        [Parameter(Mandatory)]
        [string[]]$GameNames
    )

    if (-not (Test-Path -Path $RomRoot)) {
        throw "Le dossier ROMs '$RomRoot' n'existe pas."
    }

    $names = $GameNames | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' } | Sort-Object -Unique
    $items = @()

    foreach ($name in $names) {
        $items += Get-ChildItem -Path $RomRoot -Recurse -Force -Directory | Where-Object { $_.Name -ieq $name }
        $items += Get-ChildItem -Path $RomRoot -Recurse -Force -File -Filter "$name.zip"
    }

    return $items | Select-Object -ExpandProperty FullName -Unique
}

function Confirm-Deletion {
    param(
        [Parameter(Mandatory)]
        [string[]]$Paths,
        [Parameter()]
        [string[]]$Categories = @()
    )

    Write-Host "`nLes $($Paths.Count) fichiers suivants seront supprimés :"
    $Paths | ForEach-Object { Write-Host " - $_" }

    if ($Categories) {
        Write-Host "`nCes $($Paths.Count) jeux sont issus des catégories suivantes :"
        $Categories | ForEach-Object { Write-Host " - $_" }
        Write-Host 'Voulez-vous les supprimer de votre set de ROMs ?'
    }

    $answer = Read-Host 'Confirmez-vous le nettoyage ? (O/N)'
    return $answer.Trim().ToLower() -in @('o', 'oui', 'y', 'yes')
}

function Remove-RomItems {
    param(
        [Parameter(Mandatory)]
        [string[]]$Paths
    )

    foreach ($path in $Paths) {
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

$UrlIndex = 'https://www.progettosnaps.net/dats/MAME/'
try {
    Write-Host "`nRécupération de la dernière version disponible..."
    $archiveInfo = Get-LatestDatArchive -IndexUrl $UrlIndex
    Write-Host "Version détectée : $($archiveInfo.NumericVersion)"

    Write-Host "`nRécupération du fichier pS_category pour cette version..."
    $categoryZipPath = Download-CategoryZip -NumericVersion $archiveInfo.NumericVersion
    Write-Host "Dernier ZIP complémentaire récupéré : $(Split-Path -Leaf $categoryZipPath)"

    $tempPath = if ([string]::IsNullOrWhiteSpace($env:TEMP)) { [System.IO.Path]::GetTempPath() } else { $env:TEMP }
    $categoryExtractRoot = Join-Path -Path $tempPath -ChildPath "MAME_Category_Extract_$($archiveInfo.NumericVersion)"
    Extract-ZipArchive -ZipPath $categoryZipPath -ExtractFolder $categoryExtractRoot | Out-Null
    Write-Host "ZIP extrait dans : $categoryExtractRoot"

    $categoryIniPath = Get-CategoryIniFilePath -ExtractRoot $categoryExtractRoot
    Write-Host "Fichier category.ini trouvé : $categoryIniPath"

    $casinoCategoryInfo = Get-CasinoCardsFromCategoryIni -CategoryIniPath $categoryIniPath
    $casinoCategoryGames = $casinoCategoryInfo.Games
    $casinoCategorySections = $casinoCategoryInfo.Sections

    Write-Host "Jeux sous [Casino / Cards] :"
    if ($casinoCategoryGames) {
        $casinoCategoryGames | ForEach-Object { Write-Host "- $_" }
    } else {
        Write-Host 'Aucun jeu trouvé dans la section [Casino / Cards].'
    }
} catch {
    Write-Host "Impossible de préparer les fichiers complémentaires pour le nettoyage : $($_.Exception.Message)"
    $categoryIniPath = $null
    $casinoCategoryGames = @()
}

while ($true) {
    Write-Host "`nQue souhaitez-vous faire ?"
    Write-Host "1) Supprimer les jeux de machines de casino"
    Write-Host "2) Lister les ROMs sélectionnées avant suppression"
    Write-Host "3) Quitter"
    if ($MenuChoiceFromParam) {
        $Choix = $MenuChoiceFromParam
    } else {
        $Choix = Read-Host 'Entrez le numéro de l’option'
    }

    switch ($Choix) {
        '1' {
            Write-Host 'Option sélectionnée : Supprimer les jeux de machines de casino'
            if (-not $categoryIniPath) {
                Write-Host 'Impossible de traiter les jeux Casino sans le fichier category.ini.'
                continue
            }

            if ($casinoCategoryGames) {
                Write-Host "Jeux listés dans [Casino / Cards] du category.ini :"
                $casinoCategoryGames | ForEach-Object { Write-Host "- $_" }
            } else {
                Write-Host "Aucun jeu listé dans [Casino / Cards] du category.ini."
            }

            $allGameNames = $casinoCategoryGames | Where-Object { $_ -ne $null -and $_.Trim() -ne '' } | Sort-Object -Unique
            if (-not $allGameNames) {
                Write-Host 'Aucune correspondance de nom de jeu à comparer avec le dossier ROMS.'
                continue
            }

            try {
                $itemsToDelete = Get-RomItemsToDelete -RomRoot $RepertoireRomsMAME -GameNames $allGameNames
            } catch {
                Write-Host "Erreur lors de la recherche des éléments dans le dossier ROMS : $($_.Exception.Message)"
                continue
            }

            if (-not $itemsToDelete -or $itemsToDelete.Count -eq 0) {
                Write-Host 'Aucun répertoire ou fichier ZIP correspondant aux jeux Casino n’a été trouvé dans le dossier ROMS.'
                continue
            }

            if (Confirm-Deletion -Paths $itemsToDelete -Categories $casinoCategorySections) {
                Remove-RomItems -Paths $itemsToDelete
                Write-Host "Suppression terminée : $($itemsToDelete.Count) éléments supprimés."
            } else {
                Write-Host 'Nettoyage annulé, retour au menu.'
            }

            continue
        }
        '2' {
            Write-Host 'Option sélectionnée : Lister les ROMs sélectionnées avant suppression'
            $ListeRomsSelectionneesAvantSuppression | ForEach-Object { Write-Host " - $_" }
            continue
        }
        '3' {
            Write-Host 'Fin du script.'
            break
        }
        default {
            Write-Host 'Option non valide. Veuillez choisir un numéro valide.'
            continue
        }
    }

    if ($MenuChoiceFromParam) {
        break
    }
}
