"""Run OpenROAD against a staged working directory and publish a successful log."""

import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
IMAGE_TAG = "ghcr.io/librelane/librelane:3.0.14"
IMAGE_DIGEST = "ghcr.io/librelane/librelane@sha256:f91b21d75f79871f9ccf37451020b5d2f7b3236881a997ff709c561e8280a30f"


def cached_image():
    try:
        daemon = subprocess.run(["docker", "info"], capture_output=True, text=True, timeout=15)
    except FileNotFoundError:
        raise SystemExit(
            "Docker was not found on PATH. Install Docker or configure DOOM_CPU_OPENROAD_EXECUTABLE."
        )
    except subprocess.TimeoutExpired:
        raise SystemExit(
            "Docker did not respond. Check the active Docker context, DOCKER_HOST, or DOCKER_CONTEXT."
        )
    if daemon.returncode:
        detail = daemon.stderr.strip()
        raise SystemExit(
            "Docker daemon unavailable. Start the daemon for the active context or check DOCKER_HOST and DOCKER_CONTEXT.\n"
            + detail
        )

    image = subprocess.run(
        ["docker", "image", "inspect", IMAGE_TAG], capture_output=True, text=True
    )
    provision = (
        f"Provision {IMAGE_TAG} with digest {IMAGE_DIGEST.split('@', 1)[1]} in the active Docker daemon. "
        "See the image setup in AGENTS.md or configure DOOM_CPU_OPENROAD_EXECUTABLE."
    )
    if image.returncode:
        raise SystemExit(
            f"The required local Docker image {IMAGE_TAG} is unavailable. {provision}\n{image.stderr.strip()}"
        )
    (metadata,) = json.loads(image.stdout)
    if IMAGE_DIGEST not in (metadata["RepoDigests"] or []):
        raise SystemExit(
            f"The local Docker image {IMAGE_TAG} does not match the pinned digest. {provision}"
        )
    return metadata["Id"]


def docker_run(work_dir, environment, arguments):
    image = cached_image()
    user = f"{os.getuid()}:{os.getgid()}" if hasattr(os, "getuid") else "1000:1000"
    command = [
        "docker",
        "run",
        "--rm",
        "--pull=never",
        "--network=none",
        "--user",
        user,
        "--volume",
        f"{work_dir}:/work",
        "--workdir",
        "/work",
        "--entrypoint",
        "openroad",
    ]
    for key, value in environment.items():
        command.extend(["--env", f"{key}={value}"])

    result = capture(command + [image, *arguments])
    # Older Docker engines cannot scan the Nix image's unusually long group line.
    if (
        result.returncode
        and "unable to find groups" in result.stdout
        and "token too long" in result.stdout
    ):
        with tempfile.TemporaryDirectory() as directory:
            image_id = Path(directory) / "image-id"
            build = capture(
                [
                    "docker",
                    "build",
                    "--pull=false",
                    "--network=none",
                    "--build-arg",
                    f"OPENROAD_BASE={image}",
                    "--iidfile",
                    str(image_id),
                    str(HERE / "container"),
                ],
                env={**os.environ, "DOCKER_BUILDKIT": "0"},
            )
            if build.returncode:
                raise SystemExit(
                    f"Could not prepare the local OpenROAD compatibility image.\n{build.stdout}"
                )
            result = capture(command + [image_id.read_text().strip(), *arguments])
    return result


def capture(command, **options):
    return subprocess.run(
        command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **options
    )


def run_openroad(work_dir, script, log, threads, executable=None, environment=None):
    work_dir = work_dir.resolve()
    try:
        script_path = script.resolve().relative_to(work_dir).as_posix()
    except ValueError:
        raise SystemExit(
            f"Stage the OpenROAD script '{script}' inside the work directory '{work_dir}'."
        )
    if threads < 1:
        raise SystemExit("OpenROAD threads must be at least 1.")
    environment = environment or {}
    arguments = ["-no_init", "-threads", str(threads), "-exit", script_path]
    if executable:
        try:
            result = capture(
                [executable, *arguments], cwd=work_dir, env={**os.environ, **environment}
            )
        except OSError as error:
            raise SystemExit(f"Could not launch OpenROAD executable '{executable}' ({error}).")
    else:
        result = docker_run(work_dir, environment, arguments)

    print(result.stdout, end="")
    if result.returncode:
        raise SystemExit(result.returncode)
    with tempfile.NamedTemporaryFile(mode="w", dir=log.parent, delete=False) as output:
        output.write(result.stdout)
    os.replace(output.name, log)
