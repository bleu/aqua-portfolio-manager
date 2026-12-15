"""Propose independently reviewed GitOps releases from audited image digests."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

INFRA = "bleu/bleu-infra"
COMPONENTS = ("indexer", "arbitrageur")


def release_values(component, image_digest, source_run, source_revision):
    if component not in COMPONENTS or not re.fullmatch(r"sha256:[0-9a-f]{64}", image_digest):
        raise ValueError("Invalid Aqua PM image")
    if not re.fullmatch(r"[1-9][0-9]*", source_run) or not re.fullmatch(r"[0-9a-f]{40}", source_revision):
        raise ValueError("Invalid source run or commit")
    return (
        f"{component}:\n"
        f"  image: ghcr.io/bleu/aqua-portfolio-manager-{component}@{image_digest}\n"
        f"# source-run: {source_run}\n"
        f"# source-revision: {source_revision}\n"
    )


def run(directory, *command, capture=False):
    return subprocess.run(
        command, cwd=directory, check=True, text=True, capture_output=capture, timeout=60
    ).stdout


def propose(infra, component, value, digest, revision, source_run):
    app = f"aqua-pm-{component}"
    relative = Path("deployments/hetzner-atual") / app / "release.values.yaml"

    def git(*args, capture=False):
        return run(infra, "git", *args, capture=capture)

    git("fetch", "origin", "main")
    git("switch", "--detach", "FETCH_HEAD")
    old = (infra / relative).read_text()
    previous = re.search(r"^# source-run: ([1-9][0-9]*)$", old, re.MULTILINE)
    if previous and int(previous[1]) >= int(source_run):
        print(f"{app}: already published or superseded")
        return

    branch = f"joao/infra-{app}-{revision[:12]}-{digest[7:19]}"
    existing = run(infra, "gh", "pr", "list", "--repo", INFRA, "--base", "main",
                   "--head", branch, "--state", "all", "--json", "number", capture=True)
    if json.loads(existing):
        print(f"{app}: proposal already exists")
        return

    title = f"chore: release {app}"
    if git("ls-remote", "--heads", "origin", branch, capture=True).strip():
        git("fetch", "origin", branch)
        if git("show", f"FETCH_HEAD:{relative}", capture=True) != value:
            raise ValueError(f"{app}: existing branch does not match this release")
    else:
        (infra / relative).write_text(value)
        git("add", "--", str(relative))
        git("-c", "user.name=João Victor Assis da Silveira", "-c", "user.email=joao@bleu.studio",
            "commit", "-m", title)
        git("push", "origin", f"HEAD:refs/heads/{branch}")

    metadata = json.dumps({"revision": revision, "digest": digest, "run": int(source_run)}, separators=(",", ":"))
    text = (
        f"Promote the audited ARM64 image for {app}.\n\n"
        f"Source workflow run https://github.com/bleu/aqua-portfolio-manager/actions/runs/{source_run}\n\n"
        f"<!-- {app}-auto-release-v1 {metadata} -->\n"
    )
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as body:
        body.write(text)
        body.flush()
        run(infra, "gh", "pr", "create", "--repo", INFRA, "--base", "main", "--head", branch,
            "--title", title, "--body-file", body.name)


def main():
    infra, digests = map(Path, sys.argv[1:])
    if os.environ["GITHUB_REF"] != "refs/heads/main":
        raise ValueError("GitOps releases require main")
    revision, source_run = os.environ["GITHUB_SHA"], os.environ["GITHUB_RUN_ID"]
    values = {}
    for component in COMPONENTS:
        digest = (digests / f"{component}.digest").read_text().strip()
        values[component] = (digest, release_values(component, digest, source_run, revision))
    for component, (digest, value) in values.items():
        propose(infra, component, value, digest, revision, source_run)


if __name__ == "__main__":
    main()
