# Charge les exports du run avec R de base.
lire_calypso <- function(dossier = ".") {
  lire <- function(nom) {
    read.csv(file.path(dossier, "donnees", paste0(nom, ".csv")),
             fileEncoding = "UTF-8", stringsAsFactors = FALSE)
  }
  list(etapes = lire("etapes"), familles = lire("familles"), tests = lire("tests"))
}

tracer_verdicts <- function(familles) {
  colonnes <- c("passed", "failed", "errors", "skipped", "xfailed", "xpassed")
  legende <- c("Réussis", "Échecs", "Erreurs", "Sautés", "XFAIL", "XPASS")
  couleurs <- c("#117957", "#b82640", "#6b2557", "#7d899b", "#4d62a5", "#ab6c13")
  mesures <- as.matrix(familles[, colonnes, drop = FALSE])
  presentes <- rowSums(mesures, na.rm = TRUE) > 0
  if (!any(presentes)) {
    plot.new()
    title("Aucun verdict pytest enregistré")
    return(invisible(NULL))
  }
  ancien <- par(mar = c(7, 9, 3, 1) + 0.1)
  on.exit(par(ancien))
  m <- t(mesures[presentes, , drop = FALSE])
  barplot(m, names.arg = paste(familles$mode[presentes], familles$famille[presentes], sep = " / "),
          col = couleurs, border = NA, horiz = TRUE, las = 1, cex.names = 0.8,
          main = "Verdicts pytest par famille", xlab = "Nombre de verdicts")
  legend("bottom", inset = c(0, -0.24), legend = legende, fill = couleurs, border = NA,
         bty = "n", horiz = TRUE, xpd = NA, cex = 0.8)
}
