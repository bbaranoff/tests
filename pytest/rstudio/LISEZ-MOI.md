# Sources du rapport Calypso

1. Décompresse l’archive entière, puis ouvre `Banc-Calypso.Rproj` dans RStudio.
2. Ouvre `rapport.qmd` et clique sur **Render** pour générer le HTML avec Quarto.
   Le rapport principal ne nécessite aucun paquet R.
3. La variante `rapport.Rmd` se rend avec **Knit** (`rmarkdown` et `knitr`).

`donnees/` contient les CSV UTF-8 (étapes, familles et verdicts par phase) et
les informations du run en JSON. `preuves/` contient les sorties et sources
détaillées disponibles pour ce lancement. Garde ces dossiers avec le projet
pour que les liens relatifs et les graphiques restent utilisables.

Pour explorer les données dans la console RStudio :

```r
source("analyse.R", encoding = "UTF-8")
bilan <- lire_calypso()
head(bilan$tests)
tracer_verdicts(bilan$familles)
```
