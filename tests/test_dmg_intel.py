"""Intel Mac packaging checks: runtime pins, build lock, entitlements, and guards."""

from __future__ import annotations

import importlib.util
import plistlib
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]


def load_dmg_brain(monkeypatch: pytest.MonkeyPatch, arch: str):
    monkeypatch.setenv("FREEFALL_DMG_ARCH", arch)
    spec = importlib.util.spec_from_file_location(f"dmg_brain_{arch}", ROOT / "scripts" / "dmg_brain.py")
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_both_mac_runtimes_match_version_and_have_valid_hashes(monkeypatch):
    arm = load_dmg_brain(monkeypatch, "arm64")
    intel = load_dmg_brain(monkeypatch, "x86_64")
    assert not arm.INTEL and intel.INTEL
    assert arm.RUNTIME["python"] == intel.RUNTIME["python"]
    assert arm.RUNTIME["release"] == intel.RUNTIME["release"]
    assert "aarch64-apple-darwin" in arm.RUNTIME["asset"]
    assert "x86_64-apple-darwin" in intel.RUNTIME["asset"]
    assert arm.RUNTIME["sha256"] != intel.RUNTIME["sha256"]
    for rt in (arm.RUNTIME, intel.RUNTIME):
        assert re.fullmatch(r"[0-9a-f]{64}", rt["sha256"])


def test_intel_source_built_packages_exist_in_brain_lock(monkeypatch):
    dmg = load_dmg_brain(monkeypatch, "x86_64")
    lock_text = dmg.LOCK.read_text(encoding="utf-8")
    for pkg in dmg.INTEL_SOURCE_BUILT:
        block = dmg.lock_block(lock_text, pkg)
        assert block, f"missing {pkg} block in brain-lock.txt"
        parsed = dmg.parse_lock(block)
        assert list(parsed) == [pkg]
        assert parsed[pkg][1], f"no hashes for {pkg}"
    # Removing the source-built blocks leaves the rest of the lock valid.
    stripped = lock_text
    for pkg in dmg.INTEL_SOURCE_BUILT:
        stripped = stripped.replace(dmg.lock_block(stripped, pkg), "")
    remaining = dmg.parse_lock(stripped)
    for pkg in dmg.INTEL_SOURCE_BUILT:
        assert pkg not in remaining
    assert "pydantic-core" in remaining


def test_cryptography_build_lock_parses_with_hashes(monkeypatch):
    dmg = load_dmg_brain(monkeypatch, "x86_64")
    assert dmg.BUILD_LOCK.is_file()
    parsed = dmg.parse_lock(dmg.BUILD_LOCK.read_text(encoding="utf-8"))
    assert "maturin" in parsed
    version, hashes = parsed["maturin"]
    assert version and len(hashes) >= 1
    assert re.fullmatch(r"[0-9a-f]{64}", dmg.OPENSSL["sha256"])
    assert dmg.OPENSSL_PREFIX == "/var/empty/freefall-openssl"


def test_smoke_imports_include_coremedia_and_avfoundation(monkeypatch):
    dmg = load_dmg_brain(monkeypatch, "x86_64")
    assert "CoreMedia" in dmg.SMOKE_IMPORTS
    assert "AVFoundation" in dmg.SMOKE_IMPORTS


@pytest.mark.parametrize(("arch", "wanted"), [("arm64", False), ("x86_64", True)])
def test_brain_entitlements_add_ffi_exception_only_on_intel(monkeypatch, tmp_path, arch, wanted):
    dmg = load_dmg_brain(monkeypatch, arch)
    for adhoc in (True, False):
        ents = plistlib.loads(dmg.brain_entitlements(adhoc, tmp_path / arch).read_bytes())
        assert ents.get(dmg.INTEL_FFI_ENTITLEMENT, False) is wanted
        assert ents.get("com.apple.security.cs.disable-library-validation", False) is adhoc


def test_swift_sources_carry_intel_and_sdk_guards():
    update_swift = (ROOT / "app/Sources/FreefallCore/UpdateCheck.swift").read_text(encoding="utf-8")
    assert "#if arch(x86_64)" in update_swift
    assert '"macos-x86_64"' in update_swift
    app_names = (ROOT / "app/Sources/FreefallClient/ApplicationNames.swift").read_text(encoding="utf-8")
    assert "#if compiler(>=6.1)" in app_names


@pytest.mark.parametrize(
    "rel", ["scripts/build_dmg.sh", "scripts/check_dmg.sh", "scripts/install.sh", "docs/install.sh"]
)
def test_shell_scripts_have_valid_posix_syntax(rel):
    sh = shutil.which("sh")
    if not sh:
        pytest.skip("sh not installed")
    res = subprocess.run([sh, "-n", str(ROOT / rel)], capture_output=True, text=True)
    assert res.returncode == 0, res.stderr
