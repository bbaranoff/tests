"""mobile — osmocon, le mobile osmocom-bb, le camp, la LU, le chiffrement. Commun."""
import re

import pytest

import banc

pytestmark = [pytest.mark.banc_mobile, pytest.mark.commun]


def test_osmocon_romload_fini():
    banc.require_log("osmocon")
    assert banc.count("osmocon", r"your code is running now") >= 1, "osmocon : romload jamais termine"


def test_mobile_vty_repond():
    assert banc.alive("mobile"), "process mobile absent"
    assert banc.port_open(banc.MOB_VTY), f"VTY mobile {banc.MOB_VTY} muette"
    assert "MS '1' is" in banc.show_ms()


def test_imsi_du_mobile_est_celle_de_sa_conf():
    im = banc.imsi()
    assert len(im) == 15, f"IMSI illisible dans {banc.MOB_CFG}"
    out = banc.vty(banc.MOB_VTY, "show subscriber 1")
    assert im in out, f"la VTY ne presente pas l'IMSI {im}"


def test_campe_c3():
    # C2 « stored cell selection » est un etat TRANSITOIRE (reselection) : un
    # snapshot malchanceux pendant un recalage ne doit pas faire echouer le camp.
    # On laisse le mobile revenir en C3 camped (poll), sinon echec sur le dernier etat.
    import time
    ms = ""
    for _ in range(12):
        ms = banc.show_ms()
        if "C3 camped normally" in ms:
            assert re.search(r"ARFCN=\S+ CGI=\S+", ms), ms[-300:]
            return
        time.sleep(1)
    etat = re.search(r"cell selection state: .*", ms)
    pytest.fail("mobile pas en C3 camped apres 12 s : %s" % (etat.group(0) if etat else ms[-300:]))


def test_sysinfo_bcch_decodes():
    banc.require_log("mobile")
    for si in ("1", "2", "4"):
        assert banc.count("mobile", rf"New SYSTEM INFORMATION {si}\b") >= 1, f"SI{si} jamais decode"


def test_location_updating_accept():
    banc.require_log("mobile")
    assert banc.count("mobile", r"LOCATION UPDATING ACCEPT") >= 1
    assert banc.count("mobile", r"LOCATION UPDATING REJECT") == 0


def test_mm_normal_service():
    ms = banc.show_ms()
    # [2026-12-29] during a call « show ms » gives the MM connection state, not the service state.
    if re.search(r"call control state: (?!NULL)\S+", ms) and "normal service" not in ms:
        pytest.skip("appel en cours : etat MM de la connexion, pas du service")
    assert "normal service" in ms, "MM pas en service normal"


def test_authentification_et_chiffrement():
    banc.require_log("mobile")
    banc.exiger_chiffrement()
    assert banc.count("mobile", r"AUTHENTICATION REQUEST") >= 1, "pas d'authentification"
    assert banc.count("mobile", r"CIPHERING MODE COMPLETE") >= 1, "chiffrement jamais complete"


def test_tmsi_attribue():
    banc.require_log("mobile")
    assert banc.count("mobile", r"got TMSI") >= 1


def test_mobile_sans_crash_ni_vty_bind():
    banc.require_log("mobile")
    assert banc.count("mobile", r"Segmentation fault|Aborted|core dumped") == 0
    assert banc.count("mobile", r"Address already in use|Cannot bind telnet|Cannot init VTY") == 0
