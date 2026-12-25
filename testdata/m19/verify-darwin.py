import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


def run(args, *, environment=None, exit_code=0):
    completed = subprocess.run(
        args, env=environment, capture_output=True, text=True, timeout=30, check=False
    )
    assert completed.returncode == exit_code, (args, completed.stdout, completed.stderr)
    return completed


def checksum(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def dependency_digests(path, known=None):
    if known is None:
        known = {}
    lines = run(["otool", "-L", path]).stdout.splitlines()
    for line in lines[2:]:
        dependency = line.strip().split(" (compatibility version ", 1)[0]
        if dependency.startswith(("/usr/lib/", "/System/Library/")):
            continue
        assert dependency.startswith("/"), dependency
        if dependency not in known:
            known[dependency] = checksum(dependency)
            dependency_digests(dependency, known)
    return known


def write_policy(policy, name, library, abi, symbols, *, expected_digest=None):
    policy.write_text(
        json.dumps(
            {
                "libraries": {
                    name: {
                        "path": str(library),
                        "sha256": expected_digest or checksum(library),
                        "abi": abi,
                        "dependencies": dependency_digests(library),
                        "symbols": symbols,
                    }
                }
            }
        )
    )


def verify_fixture(runner, fixtures, work, environment, legacy_runner):
    library = work / "fixture.dylib"
    run(
        ["clang", "-arch", "arm64", "-dynamiclib", "-install_name", library,
         "-current_version", "1.0.0", "-o", library, fixtures / "native-fixture.c"]
    )
    bindings = {
        "signed_identity": "(i32)->i32",
        "unsigned_max": "()->u32",
        "unsigned_identity": "(u32)->u32",
        "never_exported": "()->u32",
        "release_count": "()->i32",
        "acquire": "()->owned:Fixture:release",
        "acquire_null": "()->owned:Fixture:release",
        "read_owned": "(handle)->i32:Fixture",
        "read_other": "(handle)->i32:Other",
        "release": "(release)->void:Fixture",
    }
    policy = Path(environment["AXIOM_FFI_POLICY"])
    write_policy(policy, "fixture", library, "1.0.0", bindings)
    artifact = work / "fixture.axb"
    run([runner, "build", "-o", artifact, fixtures.parent / "m73-scope-tracing/adapted/m19/fixture.ax"])
    assert artifact.read_bytes()[8:12] == b"\x03\x00\x0b\x00"
    marker = work / "loaded"
    environment = {**environment, "AXIOM_FFI_LOAD_MARKER": str(marker)}

    def scalar(mode, status, with_environment):
        result = run([runner, "run", artifact, "--", mode], environment=with_environment)
        assert result.stdout == f"status {status}\n", (mode, result.stdout, result.stderr)

    scalar("denied", 2, {**environment, "AXIOM_CAPABILITIES": ""})
    scalar("undeclared", 2, environment)
    scalar("unsupported", 0, environment)
    scalar("range", 5, environment)
    write_policy(policy, "fixture", library, "1.0.0", bindings, expected_digest="0" * 64)
    scalar("identity", 3, environment)
    wrong_version = work / "wrong-version.dylib"
    run(
        ["clang", "-arch", "arm64", "-dynamiclib", "-install_name", wrong_version,
         "-current_version", "2.0.0", "-o", wrong_version, fixtures / "native-fixture.c"]
    )
    write_policy(policy, "fixture", wrong_version, "1.0.0", bindings)
    scalar("version", 3, environment)
    missing_image = json.loads(policy.read_text())
    missing_image["libraries"]["fixture"]["path"] = str(work / "absent.dylib")
    policy.write_text(json.dumps(missing_image))
    scalar("missing-image", 3, environment)
    assert not marker.exists(), "a rejected call loaded a library"
    write_policy(policy, "fixture", library, "1.0.0", bindings)
    scalar("missing", 4, environment)
    assert marker.read_text() == "loaded\n"
    bindings["use_count"] = "()->i32"
    write_policy(policy, "fixture", library, "1.0.0", bindings)
    result = run([runner, "run", artifact, "--", "live"], environment=environment)
    assert result.stdout == "42\n", result.stdout
    if legacy_runner:
        rejected = run([legacy_runner, "run", artifact], environment=environment, exit_code=2)
        assert "unsupported Axiom" in rejected.stderr, rejected.stderr
    print("scalar approval, ABF version, and ownership passed")


def verify_scope(runner, fixtures, work, environment):
    policy = work / "scope.json"
    policy.write_text('{"allowedScopes":["memory"]}')
    sentinel = work / "preserve.axb"
    sentinel.write_text("preserve\n")
    absent = work / "absent.axb"
    environment = {**environment, "AXIOM_DIAGNOSTIC_FORMAT": "json-v1"}
    cases = [
        ([], fixtures / "scoped.ax"),
        (["--scope-policy", policy], fixtures / "scope-executable.ax"),
    ]
    for options, source in cases:
        for arguments in (["check", *options, source],
                          ["build", *options, "-o", sentinel, source],
                          ["build", *options, "-o", absent, source]):
            denied = run([runner, *arguments], environment=environment, exit_code=1)
            assert "AX106" in denied.stderr and "unclassifiedBoundary" in denied.stderr, denied.stderr
    assert sentinel.read_text() == "preserve\n" and not absent.exists()
    print("group and executable scope gates passed")


def verify_ffmpeg(runner, fixtures, work, environment, library):
    signatures = {
        "avutil_version": "()->u32",
        "av_frame_alloc": "()->owned:AVFrame:av_frame_free",
        "av_frame_free": "(release)->void:AVFrame",
    }
    write_policy(Path(environment["AXIOM_FFI_POLICY"]), "avutil", library, "59.39.100", signatures)
    reference = work / "ffmpeg-reference"
    run(["clang", "-arch", "arm64", "-o", reference, fixtures / "ffmpeg-reference.c"])
    expected = run([reference, library]).stdout
    artifact = work / "ffmpeg.axb"
    run([runner, "build", "-o", artifact, fixtures.parent / "m73-scope-tracing/adapted/m19/ffmpeg.ax"])
    result = run([runner, "run", artifact], environment=environment)
    assert result.stdout == expected, (expected, result.stdout, result.stderr)
    print(f"FFmpeg matched C version {expected.strip()} and released AVFrame")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("axiom", type=Path)
    parser.add_argument("--ffmpeg-libavutil", type=Path)
    parser.add_argument("--legacy-runner", type=Path)
    args = parser.parse_args()
    runner = args.axiom.resolve()
    fixtures = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix="axiom-m19-") as temporary:
        work = Path(temporary).resolve()
        environment = {
            **os.environ,
            "AXIOM_CAPABILITIES": "ffi.c",
            "AXIOM_FFI_POLICY": str(work / "ffi.json"),
        }
        verify_fixture(runner, fixtures, work, environment, args.legacy_runner)
        verify_scope(runner, fixtures, work, environment)
        if args.ffmpeg_libavutil:
            verify_ffmpeg(runner, fixtures, work, environment, args.ffmpeg_libavutil.resolve())


if __name__ == "__main__":
    main()
