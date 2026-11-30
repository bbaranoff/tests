"""Résultats pytest partagés par le banc, le GRAFCET et les rapports."""
import json
import os
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path


STATUSES = ("passed", "failed", "errors", "skipped", "xfailed", "xpassed")
PROBLEMS = {"failed", "error", "xpassed"}
FAMILIES = {"infra": "Infrastructure", "couche1": "Couche 1", "mobile": "Mobile",
            "reseau": "Réseau", "autres": "Tests sans famille", "legacy": "Suite historique"}
BADGES = {
    "pass": "✅ Réussi", "partial": "✅ Réussi avec exclusions",
    "failure": "❌ Échec", "incomplete": "❌ Run incomplet",
    "xpass": "⚠️ XPASS à vérifier", "skip": "⚪ Aucun test validé",
    "empty": "⚪ Aucun test sélectionné", "not_run": "⚪ Non lancé",
}


def verdict_label(verdict):
    """Libellé sans pictogramme, utilisable dans un PDF et dans les tableaux."""
    return BADGES[verdict].split(" ", 1)[1]


def counts_for(results):
    counts = Counter("errors" if r["outcome"] == "error" else r["outcome"] for r in results)
    return {k: counts[k] for k in STATUSES}


def status(counts, exit_code=0):
    if exit_code not in (0, 1, 5):
        return "incomplete"
    if exit_code == 1 or counts["failed"] or counts["errors"]:
        return "failure"
    if counts["xpassed"]:
        return "xpass"
    if counts["passed"]:
        return "partial" if counts["skipped"] or counts["xfailed"] else "pass"
    return "skip" if counts["skipped"] or counts["xfailed"] else "empty"


def exit_detail(code):
    return {0: "terminé", 1: "échecs ou erreurs", 2: "interrompu (ou collecte impossible)",
            3: "erreur interne de pytest", 4: "erreur de commande pytest",
            5: "aucun test sélectionné", 124: "délai dépassé"}.get(code, "sortie anormale")


_ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
_PART = r"\d+ (?:passed|failed|errors?|skipped|xfailed|xpassed|deselected|warnings?|rerun[s]?)"
_SUMMARY = re.compile(
    rf"=*[ \t]*(?P<counts>{_PART}(?:, {_PART})*|no tests ran) in "
    r"\d+(?:\.\d+)?s(?: \([\d:.]+\))?[ \t]*=*")


def terminal_counts(text):
    """Repli pour les anciens runs : uniquement le bilan final, jamais le traceback."""
    for line in reversed(_ANSI.sub("", text).splitlines()):
        match = _SUMMARY.fullmatch(line.strip())
        if match:
            counts = {"errors" if k == "error" else k: int(n)
                      for n, k in re.findall(r"(\d+) ([a-z]+)", match["counts"])}
            return {k: counts.get(k, 0) for k in (*STATUSES, "deselected")}
    return None


def _read(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def read_json(path):
    try:
        data = json.loads(_read(path))
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def atomic_write(path, text, *, readable=False):
    """Le lecteur voit toujours un fichier complet, même pendant une mise à jour."""
    path = Path(path)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                     prefix=f".{path.name}.", delete=False) as tmp:
        name = Path(tmp.name)
        try:
            if readable:
                os.fchmod(tmp.fileno(), 0o644)
            tmp.write(text)
            tmp.close()
            name.replace(path)
        finally:
            name.unlink(missing_ok=True)


def read_family(run_dir, name):
    run = Path(run_dir)
    folder = run / "pytest" / name
    log = run / f"existant-pytest-{name}.txt"
    terminal = terminal_counts(_read(log))
    data = read_json(folder / "results.json")
    if not isinstance(data.get("counts"), dict):
        data = {}
    recorded_code = data.get("exit_code")
    modern = type(recorded_code) is int

    # Le processus peut être tué *après* le hook : la sortie réelle du lanceur prime.
    try:
        code = int(_read(folder / "pytest.exit"))
    except ValueError:
        if modern:
            code = recorded_code
        elif terminal is not None:
            code = 1 if terminal["failed"] or terminal["errors"] else 0
        else:
            code = 2
    # Les anciens JSON fusionnaient notamment XFAIL et XPASS ; le bilan final
    # de leur console est plus précis, quand l'archive le contient encore.
    source = (data.get("counts") if modern else terminal or data.get("counts")) or {}
    counts = {k: source.get(k, 0) for k in STATUSES}
    verdict = status(counts, code)
    note = ""
    if not data and terminal is None:
        verdict = "incomplete"
        note = "Bilan pytest absent ; consulter la console."
    elif modern and terminal is not None and any(counts[k] != terminal[k] for k in STATUSES):
        verdict = "incomplete"
        note = "Les compteurs JSON et console diffèrent ; consulter les deux sources."
    return {**counts, "status": verdict, "exit_code": code,
            "deselected": data.get("deselected", (terminal or {}).get("deselected", 0)),
            "mode": data.get("mode"), "duration_s": data.get("duration_s"), "note": note,
            "unreported": data.get("unreported", 0),
            "started_at": data.get("started_at"), "tests": data.get("tests", []),
            "raw": log.name if log.is_file() else None, "json": f"{name}/results.json" if data else None,
            "report": f"{name}/test_results.md" if (folder / "test_results.md").is_file() else None}


def run_summary(run_dir):
    run = Path(run_dir)
    names = {p.stem.removeprefix("existant-pytest-") for p in run.glob("existant-pytest-*.txt")}
    for artifact in ("pytest.exit", "results.json"):
        names.update(p.parent.name for p in (run / "pytest").glob(f"*/{artifact}"))
    verdict_txt = _ANSI.sub("", _read(run / "verdict.txt"))
    mode = re.search(r"\bELEMENT MAX .*\bmode (\S+)\s+echecs", verdict_txt)
    rungs = {k: (v, note) for k, v, note in re.findall(
        r"^[ \t]*\d+[ \t]+pytest-([\w-]+)[ \t]+(OK|SAUTE|NON-TESTE|ECHEC)\b[ \t]*(.*)$", verdict_txt, re.M)}
    bats = {}
    for name in dict.fromkeys([*FAMILIES, *sorted(names | rungs.keys())]):
        if name in names:
            bats[name] = read_family(run, name)
        if name in rungs:
            rung, note = rungs[name]
            if name not in bats:
                bats[name] = {**counts_for([]), "status": "not_run", "note": note}
            if (rung == "ECHEC" and bats[name]["status"] not in ("failure", "incomplete")
                    or rung == "OK" and bats[name]["status"] == "not_run"):
                bats[name] = {**bats[name], "status": "incomplete", "note": note}
    counts = {k: sum(b[k] for b in bats.values()) for k in STATUSES}
    incomplete = any(b["status"] == "incomplete" for b in bats.values())
    code = 2 if incomplete else (1 if any(b["status"] == "failure" for b in bats.values()) else 0)
    verdict = status(counts, code) if any(b["status"] != "not_run" for b in bats.values()) else "not_run"
    return {**counts, "total": sum(counts.values()), "status": verdict,
            "batteries": bats, "source": run.name,
            "mode": mode[1] if mode else next((b["mode"] for b in bats.values() if b.get("mode")), "?")}


def _cell(text):
    return str(text).replace("&", "&amp;").replace("<", "&lt;").replace(
        ">", "&gt;").replace("|", "&#124;").replace("\n", " ")


def render_run_report(summary):
    s = summary
    bats = s["batteries"]
    starts = [b["started_at"] for b in bats.values() if b.get("started_at")]
    heading = ["# Banc Calypso — Résultats pytest", "",
               f"**Run :** `{s['source']}` · **Mode :** `{s['mode']}`"
               + (f" · **Début :** `{min(starts)}`" if starts else ""), "",
               f"## {BADGES[s['status']]}", "",
               f"**{s['passed']} réussis** · **{s['failed']} échecs** · **{s['errors']} erreurs**"
               f" · **{s['skipped']} sautés** · **{s['xfailed']} XFAIL** · **{s['xpassed']} XPASS**", "",
               "Les sauts et les échecs attendus (XFAIL) ne sont pas des validations. "
               "Une erreur de collecte ou de fixture est distincte d’un échec du test. "
               "Les tests désélectionnés sont indiqués par famille : leurs nombres ne s’additionnent pas.", "",
               "## Détail par famille", "",
               "| Famille | Verdict | Réussis | Échecs | Erreurs | Sautés | XFAIL | XPASS | Désél. | Durée tests | Preuves |",
               "|:--|:--|--:|--:|--:|--:|--:|--:|--:|--:|:--|"]
    details = []
    skips = Counter()
    for name, b in bats.items():
        label = FAMILIES.get(name, name)
        if b["status"] == "not_run":
            heading.append(f"| {label} | {BADGES['not_run']} | — | — | — | — | — | — | — | — | {_cell(b['note'])} |")
            continue
        links = [f"[{label}]({prefix}{b[key]})" for key, label, prefix in
                 (("report", "détail", ""), ("raw", "console", "../"), ("json", "JSON", "")) if b.get(key)]
        duration = f"{b['duration_s']:.2f} s" if b.get("duration_s") is not None else "—"
        cols = " | ".join(str(b[k]) for k in STATUSES)
        heading.append(f"| {label} | {BADGES[b['status']]} | {cols} | {b.get('deselected', '—')} | {duration} | {' · '.join(links)} |")
        problems = [t for t in b.get("tests", []) if t["outcome"] in PROBLEMS]
        if b["status"] in ("incomplete", "failure", "xpass") or problems:
            code = b.get("exit_code")
            line = f"- **{label}**" + (f" — pytest `{code}` ({exit_detail(code)})." if code is not None else ".")
            if b.get("note"):
                line += " " + _cell(b["note"])
            if b.get("unreported"):
                line += f" {b['unreported']} test(s) sélectionné(s) sans résultat."
            details.append(line)
        for test in b.get("tests", []):
            outcome = test["outcome"]
            reason = test.get("err_short") or "raison non disponible"
            if outcome in PROBLEMS:
                details.append(f"  - **{outcome.upper()} ({test.get('phase', 'call')})** `{test['nodeid']}` : {_cell(reason)}")
            elif outcome in ("skipped", "xfailed"):
                skips[outcome, reason] += 1
    heading += ["", "## À examiner", "", *(details or ["Aucun échec, erreur ni XPASS signalé."]),
                "", "## Sauts et échecs attendus", ""]
    heading.extend([f"- **{n} {kind}** — {_cell(reason)}" for (kind, reason), n in skips.items()]
                   or ["Aucune raison de saut ou de XFAIL enregistrée."])
    mode = s["mode"]
    flag = " --" + mode if mode in ("dsp", "grgsm", "bts", "bts-classique", "ms-magnetite") else ""
    heading += ["", "## Rejouer pytest", "", "```sh",
                f"QMD_WORKER=0 bash banc-max.sh{flag} --only=pytest",
                "```", "", "[Verdict complet du banc](../verdict.txt)", ""]
    return "\n".join(heading)


if __name__ == "__main__":
    action, run, *args = sys.argv[1:]
    if action == "verdict":
        b = read_family(run, args[0])
        verdict = ("ECHEC" if b["status"] in ("failure", "incomplete") else
                   "OK" if b["passed"] else "SAUTE")
        parts = [f"{b[k]} {k}" for k in STATUSES if b[k]]
        if b["exit_code"] or not parts:
            parts.append(f"pytest {b['exit_code']} ({exit_detail(b['exit_code'])})")
        if b["note"]:
            parts.append(b["note"])
        if b["report"]:
            parts.append(f"-> pytest/{b['report']}")
        print(f"{verdict}\t{' '.join(parts)}")
    elif action == "report":
        summary = run_summary(run)
        if summary["batteries"]:
            out = Path(run) / "pytest" / "test_results.md"
            out.parent.mkdir(exist_ok=True)
            out.write_text(render_run_report(summary), encoding="utf-8")
            print(out)
