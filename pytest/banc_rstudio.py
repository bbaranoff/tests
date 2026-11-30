"""Export portable des résultats du banc, ouvrable dans RStudio."""
import csv
import io
import json
import os
import re
import shutil
import tempfile
import zipfile
from datetime import datetime
from html import escape
from pathlib import Path
from urllib.parse import quote

from banc_reporting import FAMILIES, PROBLEMS, STATUSES, atomic_write, counts_for, read_json, run_summary, verdict_label


TEMPLATES = Path(__file__).with_name("rstudio")
ARCHIVE = "sources-rstudio.zip"
TOTALS = ("Réussis", "Échecs", "Erreurs", "Sautés", "XFAIL", "XPASS")
_STEP_FIELDS = ("ordre", "etape", "verdict", "libelle", "description", "detail")
_FAMILY_FIELDS = ("mode", "famille", "statut", *STATUSES, "exit_code", "duration_s", "deselected", "note")
_TEST_FIELDS = ("mode", "famille", "nodeid", "outcome", "phase", "duration_s", "markers", "err_short")
_ARTIFACTS = ("results.json", "pytest.exit", "log_timeline.csv", "report.md", "test_results.*", "rapport.*",
              "rapport_final.qmd", "grafcet.*", "sequence.*", "timeline.*", "pipeline*.mmd", "detail*.mmd",
              "full.mmd", "pipeline*.png", "detail*.png", "full.png", "d_*.png", "t_*.png")


def _csv(path, fields, rows):
    buf = io.StringIO(newline="")
    writer = csv.writer(buf)
    writer.writerow(fields)
    writer.writerows([row.get(field) for field in fields] for row in rows)
    atomic_write(path, buf.getvalue(), readable=True)


def _cell(value):
    text = escape(" ".join(str(value).split()), quote=False)
    # Les diagnostics sont du texte, même s'ils contiennent la syntaxe Markdown.
    return re.sub(r"[|\\`\[\]*_$~]", lambda m: f"&#{ord(m[0])};", text)


def _link(path, label):
    return f"[{label}]({quote(path.as_posix())})"


def _copy(src, project, relative):
    if not src.is_file():
        return False
    destination = project / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, destination)
    return True


def _stash_run(run, project, evidence, suites):
    for name in ("verdict.txt", "couverture.txt", "pytest/test_results.md"):
        _copy(run / name, project, evidence / name)
    for name, suite in suites.items():
        if suite.get("raw"):
            _copy(run / suite["raw"], project, evidence / suite["raw"])
        src = run / "pytest" / name
        dest = evidence / "pytest" / name
        # Les diagrammes séparés des versions précédentes étaient dans le sous-dossier daté.
        recent = max((p for p in src.glob("test_results_2*") if p.is_dir()), default=None)
        files = {}
        for folder in (recent, src):
            if folder is not None:
                for pattern in _ARTIFACTS:
                    files.update((p.name, p) for p in folder.glob(pattern) if p.is_file())
        for filename, path in files.items():
            _copy(path, project, dest / filename)


def _pytest_rows(run, mode):
    suites = run_summary(run)["batteries"]
    for name, suite in suites.items():
        if suite["status"] == "incomplete" and not suite.get("tests"):
            events = read_json(run / "pytest" / name / ".progress.json").get("tests", [])
            if events:
                suites[name] = {**suite, **counts_for(events), "tests": events}
    families = [{**suite, "mode": mode, "famille": name, "statut": suite["status"]}
                for name, suite in suites.items()]
    tests = [{**test, "mode": mode, "famille": name, "markers": ", ".join(test.get("markers", []))}
             for name, suite in suites.items() for test in suite.get("tests", [])]
    return suites, families, tests


def _report(project, meta, steps, sections, tests):
    campaign = meta["mode"] == "campagne"
    lines = ["## Synthèse", "", f"**{_cell(meta['verdict'])}** · Mode : {_cell(meta['mode'])}", "",
             f"Début : {_cell(meta['debut'])} · Dernier état enregistré : {_cell(meta['fin'])}", "",
             "## Modes de la campagne" if campaign else "## Étapes du banc", "",
             "| # | Étape | Verdict | Détail |", "|---:|---|---|---|"]
    for step in steps:
        details = " — ".join(filter(None, (step["description"], step["detail"])))
        lines.append(f"| {step['ordre']} | {_cell(step['etape'])} | {_cell(step['libelle'])} | {_cell(details)} |")

    lines += ["", "## Résultats pytest", "",
              "Les compteurs portent sur les verdicts par phase. Une réussite suivie d'une erreur de nettoyage compte dans les deux colonnes.", ""]
    for mode, evidence, suites in sections:
        if campaign:
            lines += [f"### {_cell(mode)}", ""]
        sources = [_link(evidence / name, label) for name, label in (
            ("verdict.txt", "Verdict du banc"), ("couverture.txt", "Couverture"),
            ("pytest/test_results.md", "Synthèse détaillée")) if (project / evidence / name).is_file()]
        if sources:
            lines += [" · ".join(sources), ""]
        if not suites:
            lines += ["Aucune famille pytest enregistrée.", ""]
            continue
        lines += ["| Famille | Verdict | " + " | ".join(TOTALS) + " | Sources |",
                  "|---|---|---:|---:|---:|---:|---:|---:|---|"]
        for name, suite in suites.items():
            folder = evidence / "pytest" / name
            sources = [_link(folder / filename, label) for filename, label in (
                ("test_results.qmd", "QMD"), ("test_results.Rmd", "Rmd"), ("results.json", "JSON"),
                ("log_timeline.csv", "Chronologie")) if (project / folder / filename).is_file()]
            counts = [str(suite[k]) if suite["status"] != "not_run" else "—" for k in STATUSES]
            lines.append("| " + " | ".join([_cell(FAMILIES.get(name, name)), verdict_label(suite["status"]),
                                           *counts, " · ".join(sources)]) + " |")
        lines.append("")
    if campaign and (project / "preuves/rapport.txt").is_file():
        lines += ["[Comparatif de la campagne](preuves/rapport.txt)", ""]

    issues = [t for t in tests if t["outcome"] in PROBLEMS]
    if issues:
        lines += ["## À examiner", "", "| Mode | Test | Verdict / phase | Diagnostic |", "|---|---|---|---|"]
        for test in issues:
            lines.append("| " + " | ".join(_cell(v) for v in (
                test["mode"], test["nodeid"], f"{test['outcome'].upper()} / {test.get('phase', 'call')}",
                test.get("err_short", ""))) + " |")
        lines.append("")
    lines += ["## Données pour RStudio", "",
              "- [Étapes (CSV)](donnees/etapes.csv) · [Familles (CSV)](donnees/familles.csv) · [Tests (CSV)](donnees/tests.csv)",
              "- [Informations du run (JSON)](donnees/run.json) · [Script d’analyse (R)](analyse.R)", ""]
    return "\n".join(lines)


def _archive(project):
    dest = project.parent / ARCHIVE
    with tempfile.NamedTemporaryFile(dir=dest.parent, prefix=f".{ARCHIVE}.", delete=False) as tmp:
        path = Path(tmp.name)
        try:
            os.fchmod(tmp.fileno(), 0o644)
            tmp.close()
            with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                for file in sorted(project.rglob("*")):
                    if file.is_file():
                        archive.write(file, file.relative_to(project.parent).as_posix())
            path.replace(dest)
        finally:
            path.unlink(missing_ok=True)


def export_rstudio(run, mode, started, phase, verdict, steps):
    project = run / "rstudio"
    data = project / "donnees"
    data.mkdir(parents=True, exist_ok=True)
    for filename in ("Banc-Calypso.Rproj", "_quarto.yml", "analyse.R", "LISEZ-MOI.md"):
        _copy(TEMPLATES / filename, project, Path(filename))
    units = [(mode, run, Path("preuves/run"))]
    if mode == "campagne":
        _copy(run / "rapport.txt", project, Path("preuves/rapport.txt"))
        units = [(step["etape"], run / step["etape"], Path("preuves") / step["etape"]) for step in steps
                 if re.fullmatch(r"[a-z0-9-]+", step["etape"]) and (run / step["etape"]).is_dir()]
    sections, families, tests = [], [], []
    for name, folder, evidence in units:
        suites, family_rows, test_rows = _pytest_rows(folder, name)
        _stash_run(folder, project, evidence, suites)
        sections.append((name, evidence, suites))
        families.extend(family_rows)
        tests.extend(test_rows)
    meta = {"run": run.name, "mode": mode, "phase": phase, "verdict": verdict, "debut": started,
            "fin": datetime.now().astimezone().isoformat(timespec="seconds")}
    atomic_write(data / "run.json", json.dumps(meta, indent=2, ensure_ascii=False) + "\n", readable=True)
    _csv(data / "etapes.csv", _STEP_FIELDS, steps)
    _csv(data / "familles.csv", _FAMILY_FIELDS, families)
    _csv(data / "tests.csv", _TEST_FIELDS, tests)

    title = "Campagne Calypso" if mode == "campagne" else "Banc Calypso"
    yaml = f"---\ntitle: {json.dumps(title)}\nsubtitle: {json.dumps(run.name, ensure_ascii=False)}\nlang: fr\n"
    body = _report(project, meta, steps, sections, tests)
    qmd = yaml + ("engine: markdown\nformat:\n  html:\n    theme: cosmo\n    toc: true\n    toc-title: Sommaire\n"
                  "    embed-resources: true\n---\n\n")
    rmd = yaml + ("output:\n  html_document:\n    theme: cosmo\n    toc: true\n    toc_float: true\n---\n\n")
    analysis = 'source("analyse.R", encoding = "UTF-8")\nbilan <- lire_calypso()\ntracer_verdicts(bilan$familles)\n'
    atomic_write(project / "rapport.qmd", qmd + body + "\n```r\n" + analysis + "```\n", readable=True)
    atomic_write(project / "rapport.Rmd", rmd + body + "\n```{r verdicts, echo=FALSE, fig.width=10, fig.height=6}\n"
                 + analysis + "```\n", readable=True)
    _archive(project)
