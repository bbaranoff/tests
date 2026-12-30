# banc.py — LE BANC VU PAR PYTEST : mode, journaux, VTY, compteurs.
#
# Le meme modele que /opt/GSM/tests/modules/_lib.sh, en Python : les deux
# couches 1 different par la conf du mobile (VTY 4247 dans les deux modes
# depuis le passage de _lib.sh a 4247 ; CALYPSO_MOBILE_VTY la force), la conf
# qu'il ouvre, et l'endroit ou leurs journaux tombent (qosmo :
# /run/user/<uid>/osmo-nitb/logs ; c54x_exe/run.sh : /tmp/c54x-pont). Le pont
# ecrit toujours /dev/shm/pont.log. Rien ici ne modifie le banc.
from __future__ import annotations

import os
import re
import socket
import subprocess
import time
from pathlib import Path

import pytest

ANSI = re.compile(r"\x1b\[[0-9;]*m")
DSPDIR = Path("/tmp/c54x-pont")
PONT_LOG = Path("/dev/shm/pont.log")
SMS_TXT = Path("/root/.osmocom/bb/sms.txt")
MSC_VTY, BSC_VTY, HLR_VTY, STP_VTY, BTS_VTY, MGW_VTY = 4254, 4242, 4258, 4239, 4241, 4243


def port_open(port: int, host="127.0.0.1", timeout=1.0) -> bool:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def alive(pattern: str) -> bool:
    return subprocess.run(["pgrep", "-f", "--", pattern], capture_output=True).returncode == 0


def _detect_mode() -> str:
    m = os.environ.get("CALYPSO_MODE", "").strip().lower()
    if m in ("dsp", "grgsm"):
        return m
    if alive(r"c54x_exe[^ ]* --arm"):
        return "dsp"
    return "grgsm"


MODE = _detect_mode()
# 4247 dans les deux modes (_lib.sh) : le 4347 du DSP faisait echouer pytest-mobile
# sur une VTY muette alors que le mobile repondait sur 4247.
MOB_VTY = int(os.environ.get("CALYPSO_MOBILE_VTY") or 4247)


def _mob_cfg() -> Path:
    """[2026-12-29] The configuration the mobile really opened: CALYPSO_MOBILE_CFG (banc-max.sh),
    else the -c of the running mobile (osmo-all: /tmp/osmo-all/mobile-*.cfg), else ~/.osmocom/bb."""
    env = os.environ.get("CALYPSO_MOBILE_CFG")
    if env and Path(env).is_file():
        return Path(env)
    r = subprocess.run(["pgrep", "-a", "-x", "mobile"], capture_output=True, text=True)
    m = re.search(r" -c (\S+)", r.stdout)
    if m and Path(m.group(1)).is_file():
        return Path(m.group(1))
    return Path("/root/.osmocom/bb/mobile.cfg")


MOB_CFG = _mob_cfg()
# [2026-12-29] osmo-all: the DSP writes dspcon.log, QEMU (qosmocon, no osmocon) qosmocon.log,
# the bridge (« interface ») its own pont.log. Same map as log_de in modules/_lib.sh.
OSMO_ALL = Path(os.environ.get("OSMO_ALL_LOGS") or "/tmp/osmo-all")
OSMO_ALL_NOMS = {"dsp": "dspcon", "qemu": "qosmocon", "osmocon": "qosmocon"}
INTERFACE_PONT = Path(os.environ.get("INTERFACE_RUN") or "/tmp/interface") / "pont.log"


def logdir() -> Path | None:
    cands = [p for p in Path("/run/user").glob("*/osmo-nitb/logs") if p.is_dir()]
    return max(cands, key=lambda p: p.stat().st_mtime) if cands else None


def log(name: str) -> Path | None:
    """Le journal `name` (dsp, qemu, osmocon, mobile, pont, bts) pour ce mode :
    le plus recent des emplacements possibles, None s'il n'existe pas."""
    # [2026-12-29] the journal banc-max.sh names wins: the most recent of all candidates could be
    # the leftover of another montage (/tmp/c54x-pont).
    env = os.environ.get(f"CALYPSO_{name.upper()}_LOG")
    if env and Path(env).is_file() and Path(env).stat().st_size > 0:
        return Path(env)
    if name == "pont":
        cands = [INTERFACE_PONT, PONT_LOG]
    else:
        cands = [DSPDIR / f"{name}.log", OSMO_ALL / f"{OSMO_ALL_NOMS.get(name, name)}.log"]
        ld = logdir()
        if ld:
            cands.append(ld / f"{name}.log")
    ok = [p for p in cands if p.is_file() and p.stat().st_size > 0]
    return max(ok, key=lambda p: p.stat().st_mtime) if ok else None


def qemu_stderr() -> Path | None:
    """[2026-12-29] Where the running QEMU writes its own messages (its fd 2): under osmo-all that
    is a qemu.log in the launch directory, not qosmocon.log."""
    r = subprocess.run(["pgrep", "-o", "-f", "qemu-system-arm"], capture_output=True, text=True)
    try:
        p = Path(os.readlink(f"/proc/{r.stdout.split()[0]}/fd/2"))
    except (IndexError, OSError):
        return None
    return p if p.is_file() else None


def text(name: str, tail: int = 0) -> str:
    p = log(name)
    if not p:
        return ""
    t = ANSI.sub("", p.read_text(errors="replace"))
    if name == "qemu":
        q = qemu_stderr()
        if q and q != p:
            t += "\n" + ANSI.sub("", q.read_text(errors="replace"))
    if tail:
        t = "\n".join(t.splitlines()[-tail:])
    return t


def count(name: str, regex: str, tail: int = 0) -> int:
    rx = re.compile(regex)
    return sum(1 for ln in text(name, tail).splitlines() if rx.search(ln))


def last(name: str, regex: str) -> str:
    rx = re.compile(regex)
    hits = [ln for ln in text(name).splitlines() if rx.search(ln)]
    return hits[-1] if hits else ""


def require_log(name: str) -> Path:
    p = log(name)
    if not p:
        pytest.skip(f"journal {name} absent pour le mode {MODE}")
    return p


def vty(port: int, cmd: str, wait: float = 1.0) -> str:
    """`enable` puis la commande ; on lit jusqu'au silence. Couleurs et \\r retires."""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=3) as s:
            s.sendall(f"enable\n{cmd}\n".encode())
            s.settimeout(0.3)
            buf, fin = b"", time.time() + wait + 2
            while time.time() < fin:
                try:
                    chunk = s.recv(65536)
                    if not chunk:
                        break
                    buf += chunk
                    if buf.rstrip().endswith(b"# ") or buf.rstrip().endswith(b"#"):
                        # invite revenue apres la commande : on laisse `wait` pour la suite asynchrone
                        time.sleep(wait)
                        try:
                            buf += s.recv(65536)
                        except OSError:
                            pass
                        break
                except socket.timeout:
                    continue
    except OSError:
        return ""
    return ANSI.sub("", buf.decode(errors="replace")).replace("\r", "")


def reseau_a5_0() -> bool:
    """[2026-12-30] True when the running MSC says A5/0 and nothing else. False when it allows a
    cipher, and also when its VTY does not answer: a check is never skipped on a doubt."""
    m = re.search(r"^\s*encryption a5((?: \d)+)\s*$", vty(MSC_VTY, "show running-config"), re.M)
    return bool(m) and set(m.group(1).split()) == {"0"}


def exiger_chiffrement() -> None:
    """Skip the test when the network does not cipher (osmo-all without a51)."""
    if reseau_a5_0():
        pytest.skip("reseau en A5/0 (« encryption a5 0 » au MSC) : rien a chiffrer ; osmo-all ... a51 pour l'exercer")


def show_ms() -> str:
    return vty(MOB_VTY, "show ms 1")


def msc_stats() -> dict[str, list[int]]:
    """« show statistics » du MSC : {"SMS MO": [submitted, no_receiver], ...}."""
    out = {}
    for ln in vty(MSC_VTY, "show statistics").splitlines():
        m = re.match(r"([A-Za-z /-]+?)\s*:\s*(.*)", ln)
        if m and re.search(r"\d", m.group(2)):
            out[m.group(1).strip()] = [int(x) for x in re.findall(r"\d+", m.group(2))]
    return out


def imsi() -> str:
    try:
        m = re.search(r"^\s*imsi\s+(\d{15})", MOB_CFG.read_text(), re.M)
        return m.group(1) if m else ""
    except OSError:
        return ""


def msisdn(imsi_: str) -> str:
    m = re.search(r"MSISDN:\s*(\d+)", vty(MSC_VTY, f"show subscriber imsi {imsi_}"))
    return m.group(1) if m else ""
