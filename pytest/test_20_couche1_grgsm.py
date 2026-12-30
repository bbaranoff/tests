"""couche 1 grgsm — gr-gsm dans QEMU (qosmo calypso_l1_grgsm.c) et le pont (pont.py).
Motifs = les chaines que ces programmes ecrivent. [2026-12-29] qosmo ecrit en anglais
(« gr-gsm sync: », « dedicated channel SDCCH », « A5/1 ciphering active ») sur sa sortie
d'erreur, que banc.text("qemu") lit en plus de qosmocon.log ; les anciennes chaines restent admises."""
import re

import pytest

import banc

pytestmark = [pytest.mark.banc_couche1, pytest.mark.grgsm]


def test_process_couche1():
    assert banc.alive("qemu-system-arm"), "qemu-system-arm absent"
    assert banc.alive("osmocon"), "osmocon absent"


def test_backend_grgsm_annonce():
    banc.require_log("qemu")
    assert banc.count("qemu", r"backend gr-gsm") >= 1, "qemu.log : la couche 1 gr-gsm ne s'est pas annoncee"


def test_synchro_fb_sb():
    banc.require_log("qemu")
    ln = banc.last("qemu", r"synchro gr-gsm : ARFCN=|gr-gsm sync: ARFCN=")
    assert ln, "pas de « gr-gsm sync: ARFCN=... BSIC=... » : FB/SB non decodes"
    assert re.search(r"BSIC=\d+", ln), ln


def test_pont_stats_bursts_descendants():
    banc.require_log("pont")
    ln = banc.last("pont", r"STATS fn=")
    assert ln, "pont.log sans ligne STATS"
    m = re.search(r"DL bursts=(\d+) blocs=(\d+) crc=(\d+)", ln)
    assert m, ln
    bursts, blocs, crc = map(int, m.groups())
    assert bursts > 1000, f"seulement {bursts} bursts DL"
    assert blocs > 0, "aucun bloc L2 decode"
    assert crc <= max(5, blocs // 100), f"{crc} echecs CRC pour {blocs} blocs"


def test_pont_rach_monte():
    banc.require_log("pont")
    ln = banc.last("pont", r"STATS fn=")
    m = re.search(r"rach=(\d+)", ln)
    assert m and int(m.group(1)) >= 1, f"aucun RACH publie par le firmware : {ln}"


def test_immediate_assignment_vu():
    # [2026-12-30] lu chez le mobile : hors Magnetite, le pont n'ecrit ces mots que dans « Kc lache
    # (IMMEDIATE ASSIGNMENT) », donc jamais sur un reseau en A5/0.
    banc.require_log("mobile")
    assert banc.count("mobile", r"IMMEDIATE ASSIGNMENT:") >= 1, "aucune IMMEDIATE ASSIGNMENT recue par le mobile"


def test_canal_dedie_sdcch():
    banc.require_log("qemu")
    assert banc.count("qemu", r"canal dedie SDCCH|dedicated channel SDCCH") >= 1, "aucun canal dedie SDCCH ouvert cote QEMU"


def test_chiffrement_a5_publie_et_confirme():
    banc.require_log("qemu")
    banc.exiger_chiffrement()
    assert banc.count("qemu", r"chiffrement A5/|A5/\d ciphering active") >= 1, "Kc jamais publie par le firmware"
    if banc.log("pont"):
        assert banc.count("pont", r"chiffrement descendant confirme par la BTS") >= 1, "le pont n'a pas vu la BTS chiffrer"


def test_pas_de_saut_de_frequence_non_gere():
    banc.require_log("pont")
    assert banc.count("pont", r"saut de frequence : TCH non arme") == 0, "ASSIGNMENT avec saut de frequence : hors du montage"


def test_pas_de_release_orphelin():
    banc.require_log("pont")
    assert banc.count("pont", r"CHANNEL RELEASE sans liberation du mobile") == 0


def test_qemu_sans_crash():
    banc.require_log("qemu")
    assert banc.count("qemu", r"Aborted|Segmentation fault|assertion failed|qemu: hardware error") == 0
