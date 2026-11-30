"""Rapport local du banc, régénéré à partir des verdicts du lanceur."""
import sys
from collections import Counter
from datetime import datetime
from html import escape
from pathlib import Path
from urllib.parse import quote

from banc_reporting import BADGES, FAMILIES, STATUSES, atomic_write, counts_for, read_family, read_json


STYLE = """
:root{color-scheme:light dark;--bg:#f3f6fb;--surface:#fff;--alt:#ebf0f8;--ink:#14243c;
--muted:#526279;--line:#dce4ef;--blue:#2857b9;--ok:#0a704f;--bad:#a12138;--warn:#805500}
@media(prefers-color-scheme:dark){:root{--bg:#101827;--surface:#172235;--alt:#202e45;--ink:#edf3ff;
--muted:#a9b9d0;--line:#30435e;--blue:#9cbaff;--ok:#75d3ac;--bad:#ffa0ab;--warn:#edca80}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 system-ui,sans-serif}
main{max-width:1050px;margin:auto;padding:clamp(1rem,4vw,3rem)}a{color:var(--blue);text-underline-offset:.2em}
.hero{padding:clamp(1.3rem,4vw,2.6rem);border-radius:1.4rem;background:linear-gradient(120deg,#112547,#234a88);color:#fff}
.eyebrow{font-size:.75rem;font-weight:700;letter-spacing:.19em;color:#c2d6fc;text-transform:uppercase}
h1{font-size:clamp(2rem,5vw,3.4rem);line-height:1.05;margin:.25em 0}h2{margin:0 0 .75rem;font-size:1.2rem}
p{margin:.5rem 0}.hero p{color:#e1ebfc}.hero code{color:inherit}.meta{font-size:.85rem;overflow-wrap:anywhere}
.live{display:inline-block;padding:.25rem .75rem;border-radius:3rem;background:#ffffff25;font-size:.9rem;font-weight:650}
.live[data-live]::before{content:"";display:inline-block;width:.65em;height:.65em;border-radius:50%;background:#7aebc0;margin-right:.5em}
.stats{display:grid;grid-template-columns:repeat(4,1fr);gap:.65rem;margin:1rem 0}
.stat,.card{background:var(--surface);border:1px solid var(--line);border-radius:1rem;padding:1rem}
.stat b{display:block;font-size:1.7rem;line-height:1.2;font-variant-numeric:tabular-nums}.stat span{color:var(--muted);font-size:.85rem}
.card{margin:1rem 0}.progress{accent-color:var(--blue);width:100%;height:.85rem}
nav{display:flex;flex-wrap:wrap;gap:.4rem 1.2rem;margin-top:.6rem}.muted,small{color:var(--muted)}
ol{list-style:none;padding:0;margin:0}li{display:grid;grid-template-columns:2.2rem minmax(0,1fr) auto;gap:.75rem;align-items:start;
padding:.7rem 0;border-top:1px solid var(--line);overflow-wrap:anywhere}
.index{font-size:.8rem;text-align:center;border-radius:.5rem;background:var(--alt);padding:.18rem;font-variant-numeric:tabular-nums}
.step-info{display:block;margin-top:.15rem;font-size:.85rem;white-space:pre-line}
.tag{color:var(--muted);background:var(--alt);border-radius:2rem;padding:.14rem .55rem;font-size:.8rem;font-weight:650}
.good{color:var(--ok)}.bad{color:var(--bad)}.warn{color:var(--warn)}.active{color:var(--blue)}
details+details{border-top:1px solid var(--line)}summary{cursor:pointer;padding:.65rem 0;font-weight:650}
summary .tag{margin-left:.55rem}.family-body{padding:0 0 .85rem}.links a+a{margin-left:1rem}
.scroll{overflow-x:auto}table{width:100%;border-collapse:collapse;font-size:.85rem}th,td{padding:.4rem .55rem;border-bottom:1px solid var(--line);text-align:left;vertical-align:top}
td:first-child{white-space:nowrap}td code{white-space:normal;overflow-wrap:anywhere}.note{font-size:.875rem}.err{margin-top:.15rem}
footer{font-size:.8rem;color:var(--muted);text-align:center}
@media(max-width:560px){.stats{grid-template-columns:repeat(2,1fr)}li{gap:.4rem;grid-template-columns:1.6rem minmax(0,1fr) auto}}
"""

STEPS = {"OK": ("Réussi", "good"), "ECHEC": ("Échec", "bad"), "SAUTE": ("Sauté", ""),
         "NON-TESTE": ("En attente", ""), "running": ("En cours", "active"),
         "interrupted": ("Interrompu", "warn"), "not_run": ("Non exécuté", "")}
RESULTS = {"passed": ("Réussi", "good"), "failed": ("Échec", "bad"), "error": ("Erreur", "bad"),
           "skipped": ("Sauté", ""), "xfailed": ("XFAIL", ""), "xpassed": ("XPASS", "warn")}
BADGE_TONE = {"pass": "good", "partial": "good", "failure": "bad", "incomplete": "bad", "xpass": "warn"}
LIVE_PHASES = ("running", "collecting")


def _step_state(name, verdict, phase, active):
    if name == active:
        return "running" if phase in LIVE_PHASES else "interrupted"
    if verdict == "NON-TESTE" and phase not in LIVE_PHASES:
        return "not_run"
    return verdict


def _heading(phase, counts):
    if phase == "finished":
        if counts["ECHEC"]:
            return "Terminé avec des échecs"
        return "Terminé" if counts["OK"] else "Terminé · aucune étape validée"
    return {"running": "En cours", "collecting": "Finalisation du rapport", "interrupted": "Interrompu",
            "unavailable": "Banc non démarré"}[phase]


def _link(path, title):
    return f'<a href="{quote(str(path))}">{escape(title)}</a>'


def _tag(label, color=""):
    return f'<span class="tag {color}">{escape(label)}</span>'


def _family_card(run, name, state, detail):
    folder = run / "pytest" / name
    active = state in ("running", "interrupted")
    progress = read_json(folder / ".progress.json")
    exited = (folder / "pytest.exit").is_file()
    label = FAMILIES.get(name, name)
    raw = f"existant-pytest-{name}.txt"
    links = [_link(raw, "Console pytest")] if (run / raw).is_file() else []
    if not exited and (progress or active):
        tests = progress.get("tests", [])
        counts = counts_for(tests)
        selected = progress.get("selected")
        reported = len({t["nodeid"] for t in tests if t["phase"] != "collect"})
        subtitle = f"{reported}/{selected} test(s) avec résultat" if selected is not None else "Collecte en cours"
        if state == "interrupted" or state == "ECHEC":
            badge = _tag("Bilan incomplet", "warn")
            subtitle = "Derniers résultats enregistrés avant l’arrêt."
        else:
            badge = _tag("Préparation des pièces" if progress.get("tests_done") else "En cours", "active")
    elif exited or links:
        report = read_family(run, name)
        tests, counts = report["tests"] or progress.get("tests", []), report
        badge = _tag(BADGES[report["status"]], BADGE_TONE.get(report["status"], ""))
        subtitle = report["note"]
        for key, title in (("report", "Rapport détaillé"), ("json", "Résultats JSON")):
            if report[key]:
                links.append(_link(f"pytest/{report[key]}", title))
        if report["status"] in ("failure", "incomplete", "xpass"):
            active = True  # Les diagnostics qui demandent une action restent visibles.
    elif state in ("NON-TESTE", "not_run"):
        return ""
    else:
        tests, counts = [], counts_for([])
        badge = _tag(*STEPS.get(state, STEPS["not_run"]))
        subtitle = detail
    totals = " · ".join(f"{counts[key]} {label}" for key, label in zip(
        STATUSES, ("réussis", "échecs", "erreurs", "sautés", "XFAIL", "XPASS")) if counts[key])
    rows = []
    for test in tests:
        outcome, color = RESULTS.get(test["outcome"], (test["outcome"], ""))
        reason = test.get("err_short", "")
        diagnostic = f'<div class="muted err">{escape(reason)}</div>' if reason else ""
        rows.append(f'<tr><td>{_tag(outcome, color)}</td><td><code>{escape(test["nodeid"])}</code>{diagnostic}</td>'
                    f'<td>{escape(test.get("phase", "call"))}</td></tr>')
    table = ('<div class="scroll"><table><thead><tr><th>Verdict</th><th>Test</th><th>Phase</th></tr></thead>'
             '<tbody>' + "".join(rows) + '</tbody></table></div>') if rows else ""
    return (f'<details{" open" if active else ""}><summary>{escape(label)} {badge}</summary>'
            f'<div class="family-body"><p class="note muted">{escape(" · ".join(filter(None, (totals, subtitle))))}</p>'
            f'{table}<p class="links">{" ".join(links)}</p></div></details>')


def render(run, mode, started, phase, active, steps):
    run = Path(run)
    campaign = mode == "campagne"
    live = phase in LIVE_PHASES
    counts = Counter(state for name, state, _, _ in steps if name != active)
    total = len(steps)
    completed = counts["OK"] + counts["ECHEC"] + counts["SAUTE"]
    title = "Campagne Calypso" if campaign else "Banc Calypso"
    headline = _heading(phase, counts)
    phase_note = {"interrupted": "Les verdicts enregistrés avant l’arrêt restent consultables.",
                  "unavailable": "Aucun mode n’a pu être détecté. Consulte le terminal pour choisir le mode.",
                  "collecting": "Les étapes sont terminées. Les fichiers de synthèse sont en préparation."}
    message = phase_note.get(phase, (f"Étape en cours : {active}" if active else "Suivi des verdicts et des pièces du run."))
    stats = (("Réussis", "good", counts["OK"]), ("Échecs", "bad", counts["ECHEC"]),
             ("Sautés", "", counts["SAUTE"]), ("Restants" if live else "Non terminés", "", total - completed))
    tiles = "".join(f'<div class="stat"><b class="{color}">{number}</b><span>{label}</span></div>'
                    for label, color, number in stats)
    links = [_link(path, label) for path, label in (("verdict.txt", "Verdict texte"), ("couverture.txt", "Couverture"),
             ("pytest/test_results.md", "Synthèse pytest"), ("rapport.txt", "Synthèse de campagne"),
              ("rapport.pdf", "Rapport PDF"), ("rstudio/rapport.qmd", "Source Quarto"),
              ("sources-rstudio.zip", "Projet RStudio (.zip)")) if (run / path).is_file()]
    ladder, families = [], []
    for i, (name, verdict, description, detail) in enumerate(steps, 1):
        state = _step_state(name, verdict, phase, active)
        step_label = escape(name)
        if campaign and state != "NON-TESTE" and state != "not_run":
            step_label = _link(f"{name}/rapport.html", name)
        evidence = ''.join(f'<small class="step-info">{escape(text)}</small>' for text in (description, detail) if text)
        ladder.append(f'<li><span class="index">{i:02}</span><div><strong>{step_label}</strong>{evidence}</div>'
                      f'{_tag(*STEPS[state])}</li>')
        if name.startswith("pytest-"):
            card = _family_card(run, name.removeprefix("pytest-"), state, detail)
            if card:
                families.append((name != active, card))
    panels = ('<section class="card" id="pytest"><h2>Résultats pytest</h2>' +
              "".join(card for _, card in sorted(families, key=lambda entry: entry[0])) + '</section>') if families else ""
    refresh = '<meta http-equiv="refresh" content="2">' if live else ""
    live_attr = ' data-live' if live else ''
    updated = datetime.now().astimezone().isoformat(sep=" ", timespec="seconds")
    footer = " · Rafraîchissement automatique toutes les 2 secondes" if live else ""
    return f'''<!doctype html>
<html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
{refresh}<title>{title} — {escape(run.name)}</title><style>{STYLE}</style></head><body><main>
<header class="hero"><div class="eyebrow">Rapport d’exécution</div><h1>{title}</h1>
<p class="meta"><code>{escape(run.name)}</code> · {escape(mode or 'mode à détecter')} · Début : {escape(started)}</p>
<p><span class="live"{live_attr}>{headline}</span></p><p>{escape(message)}</p></header>
<div class="stats">{tiles}</div>
<section class="card"><h2>Progression</h2><progress class="progress" value="{completed}" max="{max(1, total)}"
aria-label="Étapes avec verdict"></progress><small>{completed}/{total} étapes avec verdict</small>
<nav><a href="#echelle">Voir les étapes</a>{'<a href="#pytest">Voir les tests</a>' if panels else ''}{' '.join(links)}</nav></section>
{panels}
<section class="card" id="echelle"><h2>{'Modes de la campagne' if campaign else 'Étapes du banc'}</h2>
<ol>{''.join(ladder)}</ol></section><footer>Mis à jour : {escape(updated)}{footer}</footer></main></body></html>'''


def main():
    out, mode, started, phase, active = sys.argv[1:]
    fields = sys.stdin.buffer.read().decode("utf-8", "replace").split("\0")
    steps = list(zip(fields[0::4], fields[1::4], fields[2::4], fields[3::4], strict=False))
    run = Path(out)
    if phase not in LIVE_PHASES:
        try:
            from banc_rstudio import export_rstudio

            rows = []
            for i, (name, verdict, desc, detail) in enumerate(steps, 1):
                state = _step_state(name, verdict, phase, active)
                rows.append(dict(ordre=i, etape=name, verdict=state, libelle=STEPS[state][0],
                                 description=desc, detail=detail))
            counts = Counter(row["verdict"] for row in rows)
            export_rstudio(run, mode, started, phase, _heading(phase, counts), rows)
        except Exception as exc:
            print(f"Sources RStudio incomplètes : {exc}", file=sys.stderr)
    atomic_write(run / "rapport.html", render(run, mode, started, phase, active, steps), readable=True)


if __name__ == "__main__":
    main()
