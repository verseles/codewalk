"""Every main push, tag and dispatch path, checked for publication side effects.

Each check reads the real workflow or Makefile; each guard also has a planted
mutation (the guard removed or widened) that the same check must reject, so
a check that stops seeing its guard fails instead of passing silently.
"""
from pathlib import Path
import re
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github/workflows"
PUBLISHING = ("softprops/", "gh release create", "gh release edit", "gh release upload", "--clobber",
              "pages deploy", "wrangler", "make release", "make web", "--follow-tags",
              "repos/$GITHUB_REPOSITORY/releases", "contents: write", "deployments: write")


def read(name: str) -> str:
    return (WORKFLOWS / name).read_text(encoding="utf-8")


def jobs(text: str) -> dict[str, str]:
    """Job blocks of the repository's block-style workflow YAML."""
    body = text.split("\njobs:\n", 1)[1]
    found = re.findall(r"^  ([A-Za-z0-9_-]+):\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", body, re.M | re.S)
    return dict(found)


def triggers(text: str) -> str:
    return re.search(r"^on:\n(.*?)(?=^\S)", text, re.M | re.S).group(1).rstrip() + "\n"


def check_release(text: str) -> None:
    on = triggers(text)
    assert re.fullmatch(r"  push:\n    tags:\n      - \"v\*\"\n  workflow_dispatch:\n(    .*\n)*", on), "release triggers"
    assert re.search(r"^permissions:\n  contents: read\n", text, re.M), "release default permissions"
    found = jobs(text)
    expected_jobs = {"plan", "build-linux", "build-windows", "build-macos", "build-android", "verify", "publish"}
    assert set(found) == expected_jobs, f"release jobs {sorted(found)}"
    plan = found["plan"]
    assert "tool/release/release_plan.py" in plan, "plan runs release_plan.py"
    assert "tool/release/build_codes.py check" in plan, "plan checks the build code"
    assert "require_tag_at_commit.sh" in plan and "require_new_release.sh" in plan, "plan checks tag and release"
    assert "kind: ${{ steps.plan.outputs.kind }}" in plan, "plan exports kind"
    for job in ("build-linux", "build-windows", "build-macos", "build-android"):
        assert re.search(r"^    needs: plan$", found[job], re.M), f"{job} needs plan"
    assert 'FLUTTER_SWIFT_PACKAGE_MANAGER: "false"' in found["build-macos"], "build-macos disables SPM for speech_to_text"
    assert re.search(r"^    needs: \[plan, build-linux, build-windows, build-macos, build-android\]$",
                     found["verify"], re.M), "verify needs all builds"
    assert "tool/release/verify_v2_artifacts.py" in found["verify"], "verify runs the verifier"
    assert '--kind "${{ needs.plan.outputs.kind }}"' in found["verify"], "verify passes release kind"
    linux = found["build-linux"]
    launch = linux.find("python3 tool/release/smoke_v2_linux_release.py")
    upload = linux.find("name: codewalk-linux-${{ matrix.arch }}\n")
    assert 0 <= launch < upload, "build-linux launches the packaged bundle before it is uploaded"
    assert re.search(r"if: always\(\)\n        with:\n          name: codewalk-linux-\$\{\{ matrix\.arch \}\}-launch",
                     linux), "the launch evidence is kept even when the launch fails"
    publish = found["publish"]
    assert re.search(r"^    needs: \[plan, verify\]$", publish, re.M), "publish needs plan and verify"
    assert re.search(r"^    if: needs\.plan\.outputs\.publish == 'true'$", publish, re.M), "publish is gated"
    steps = [publish.find(script) for script in
             ("require_tag_at_commit.sh", "require_new_release.sh", "create_v2_release.sh")]
    assert min(steps) >= 0 and steps == sorted(steps), "publish rechecks before creating"
    assert RELEASE_CONCURRENCY in text, "tags publish in order and never replace a pending one"
    for name, job in found.items():
        write = "contents: write" in job
        assert write == (name == "publish"), f"only publish may write ({name})"
    builds = re.findall(r"flutter build [^\n]*(?:\n\s+--[^\n]*)*", text)
    assert len(builds) == 4, f"four builds expected, found {len(builds)}"
    for build in builds:
        assert "--target lib/main_v2.dart" in build, f"build without the v2 entry point: {build!r}"
        assert re.match(r"flutter build (linux|windows|macos|apk) --release", build), f"unexpected build: {build!r}"
    for forbidden in ("softprops/", "prerelease: false", "make_latest: true", "--clobber",
                      "pages deploy", "wrangler", "make web", "make release", "make android", "make desktop"):
        assert forbidden not in text, f"release contains {forbidden!r}"


RELEASE_CONCURRENCY = ("concurrency:\n"
                       "  group: codewalk-v2-release-${{ github.event_name == 'workflow_dispatch'"
                       " && github.ref_type == 'branch' && 'dry-run' || 'publish' }}\n"
                       "  queue: max\n")
WEB_TRIGGERS = ("  workflow_run:\n    workflows: [CI]\n    types: [completed]\n    branches: [main]\n"
                "  workflow_dispatch:\n")
WEB_IF = ("(github.event_name == 'workflow_run' && github.event.workflow_run.conclusion == 'success'"
          " && github.event.workflow_run.event == 'push' && github.event.workflow_run.head_branch == 'main'"
          " && github.event.workflow_run.head_repository.full_name == github.repository)"
          " || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')")
WEB_DEPLOY = "pages deploy build/v2/web --project-name=codewalk --branch=${{ steps.target.outputs.branch }}"
WEB_CONCURRENCY = ("concurrency:\n"
                   "  group: web-pages-${{ github.event_name == 'workflow_dispatch' && inputs.channel || 'production' }}\n"
                   "  queue: max\n")
WEB_JOB_HEAD = ("    permissions:\n      actions: read\n      contents: read\n      deployments: write\n"
                "    env:\n      SOURCE_SHA: ${{ github.event.workflow_run.head_sha || github.sha }}\n"
                "      WEB_CHANNEL: ${{ github.event_name == 'workflow_dispatch' && inputs.channel || 'production' }}\n")
# The whole pick step, byte for byte: it fails closed and is the production gate.
WEB_PICK = """      - name: Pick the main commit to deploy
        id: pick
        env:
          GH_TOKEN: ${{ github.token }}
          CLOUDFLARE_API_TOKEN: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          CLOUDFLARE_ACCOUNT_ID: ${{ secrets.CLOUDFLARE_ACCOUNT_ID }}
        run: |
          set -euo pipefail
          if [ "$WEB_CHANNEL" = production ]; then
            # The newest main push whose CI passed, whatever run triggered this one.
            sha=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs?branch=main&event=push&status=success&per_page=1" --jq '.workflow_runs[0].head_sha // empty')
          else
            sha=$SOURCE_SHA
          fi
          if [ -z "$sha" ]; then
            echo "No main push has passed CI; production keeps its deploy."; exit 1
          fi
          status=$(gh api "repos/$GITHUB_REPOSITORY/compare/$sha...main" --jq .status)
          case "$status" in
            identical|ahead) ;;
            *) echo "$sha is not on main ($status)."; exit 1 ;;
          esac
          if [ "$WEB_CHANNEL" = production ]; then
            # Never move production back, say while a newer commit's CI is rerun.
            live=$(curl -fsS --max-time 30 -H @- \\
              "https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/pages/projects/codewalk" \\
              <<< "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \\
              | jq -r '.result.canonical_deployment.deployment_trigger.metadata.commit_hash // empty')
            if [ -z "$live" ]; then
              echo "The production deployment names no commit; production keeps its deploy."; exit 1
            fi
            relation=$(gh api "repos/$GITHUB_REPOSITORY/compare/$live...$sha" --jq .status)
            case "$relation" in
              identical|ahead) ;;
              behind)
                echo "::notice::Production already runs $live, newer than $sha; nothing to deploy."; exit 0 ;;
              *) echo "$sha and the live $live are not in line ($relation); production keeps its deploy."; exit 1 ;;
            esac
          fi
          echo "sha=$sha" >> "$GITHUB_OUTPUT"

"""


def check_web(text: str) -> None:
    on = triggers(text)
    assert on.startswith(WEB_TRIGGERS) and re.fullmatch(r"(    .*\n)*", on[len(WEB_TRIGGERS):]), \
        "web runs only after CI or on a dispatch"
    assert "        default: preview\n" in on, "a dispatch defaults to the preview"
    assert WEB_CONCURRENCY in text, "each target queues its runs in order and never replaces a pending one"
    deploy = jobs(text)["deploy-web"]
    assert re.search(r"^    if: (.*)$", deploy, re.M).group(1) == WEB_IF, \
        "web deploys only after a passing CI run of a main push, or from a main dispatch"
    assert WEB_JOB_HEAD in deploy, "web job permissions and inputs"
    assert deploy.find("    steps:\n" + WEB_PICK) >= 0, "web first picks the newest passing main push, failing closed"
    order = [deploy.find(step) for step in (WEB_PICK, "make v2-web",
                                            "python3 tool/release/check_web_bundle.py build/v2/web pubspec.yaml",
                                            WEB_DEPLOY)]
    assert min(order) >= 0 and order == sorted(order), "web picks a passing main commit, builds, checks, then deploys"
    assert "ref: ${{ steps.pick.outputs.sha }}\n          persist-credentials: false\n" in deploy, \
        "web builds the commit it picked without leaving a token in the checkout"
    assert "--commit-hash=${{ steps.pick.outputs.sha }}" in deploy, "web labels the deploy with the commit it picked"
    later = deploy.split(WEB_PICK, 1)[1].split("      - name: ")[1:]
    assert later and all("        if: steps.pick.outputs.sha != ''\n" in step for step in later), \
        "every step after the pick runs only when a commit was picked"
    assert re.findall(r'echo "branch=([^"]+)"', deploy) == ["production", "main"], \
        "web deploys only under the production label or the main preview label"
    assert text.count("--branch=") == 1, "the Pages label comes only from the target step"
    for forbidden in ("make web", "guard_legacy_build", "pull_request", "cancel-in-progress"):
        assert forbidden not in text, f"web contains {forbidden!r}"


def check_read_only(name: str, text: str) -> None:
    assert re.search(r"^permissions:\n  contents: read\n", text, re.M), f"{name} default permissions"
    for forbidden in PUBLISHING:
        assert forbidden not in text, f"{name} contains {forbidden!r}"


def check_makefile(text: str) -> None:
    for target in ("web", "desktop", "android"):
        assert not re.search(rf"^{target}:", text, re.M), f"{target} would publish a build without a v2 target"
    release = re.search(r"^release:\n((?:\t.*\n)+)", text, re.M).group(1)
    assert 'if [ "$(V)" = "beta" ]' in release and 'elif [ "$(V)" = "stable" ]' in release and "exit 1" in release, \
        "release accepts only V=beta or V=stable"
    assert "tool/release/cut_beta.py" in release and "tool/release/cut_stable.py" in release, \
        "release routes through cut_beta.py and cut_stable.py"
    assert "git push" not in release and "git tag" not in release, "release pushes only through cut scripts"
    assert "--follow-tags" not in text, "no --follow-tags"


class PublicationPathTests(unittest.TestCase):
    def assert_rejected(self, check, *args):
        with self.assertRaises(AssertionError):
            check(*args)

    def test_tag_and_dispatch_publish_only_through_the_v2_release_plan(self):
        text = read("release.yml")
        check_release(text)
        for mutated in (
            text.replace("    needs: plan\n", "", 1),
            text.replace("    if: needs.plan.outputs.publish == 'true'\n", ""),
            text.replace(" --target lib/main_v2.dart", "", 1),
            text.replace("python3 tool/release/release_plan.py", "echo publish=true #", 1),
            text.replace("python3 tool/release/build_codes.py check", "true", 1),
            text + "\n# make_latest: true\n",
            text.replace("    permissions:\n      contents: write\n", "").replace(
                "permissions:\n  contents: read\n", "permissions:\n  contents: write\n", 1),
            text.replace("  workflow_dispatch:\n", "  workflow_dispatch:\n  pull_request:\n", 1),
            text.replace("bash tool/release/create_v2_release.sh", "uses: softprops/action-gh-release@v2 #"),
            text.replace('FLUTTER_SWIFT_PACKAGE_MANAGER: "false"', 'FLUTTER_SWIFT_PACKAGE_MANAGER: "true"'),
            text.replace("  queue: max\n", "  cancel-in-progress: false\n"),
            text.replace("python3 tool/release/smoke_v2_linux_release.py", "true #", 1),
            text.replace("        if: always()\n", "", 1),
        ):
            with self.subTest():
                self.assert_rejected(check_release, mutated)

    def test_the_web_deploys_only_the_newest_passing_commit_of_main(self):
        text = read("web-pages.yml")
        check_web(text)
        for mutated in (
            text.replace("github.event.workflow_run.conclusion == 'success' && ", ""),
            text.replace("github.event.workflow_run.event == 'push'", "github.event.workflow_run.event != ''"),
            text.replace("    branches: [main]\n", "    branches: ['**']\n"),
            text.replace("  workflow_dispatch:\n", "  push:\n    branches: [main]\n  workflow_dispatch:\n", 1),
            text.replace("        default: preview\n", "        default: production\n"),
            text.replace("  queue: max\n", "  cancel-in-progress: false\n"),
            text.replace("      actions: read\n", ""),
            text.replace("          set -euo pipefail\n", ""),
            text.replace("branch=main&event=push&status=success", "event=push&status=success"),
            text.replace("            echo \"No main push has passed CI; production keeps its deploy.\"; exit 1\n",
                         "            sha=$SOURCE_SHA\n"),
            text.replace("identical|ahead)", "*)"),
            text.replace("python3 tool/release/check_web_bundle.py build/v2/web pubspec.yaml", "true"),
            text.replace("--branch=${{ steps.target.outputs.branch }}", "--branch=main"),
            text.replace('preview) echo "branch=main"', 'preview) echo "branch=production"'),
            text.replace("ref: ${{ steps.pick.outputs.sha }}", "ref: ${{ env.SOURCE_SHA }}"),
            text.replace("make v2-web", "make web"),
            text.replace('relation=$(gh api "repos/$GITHUB_REPOSITORY/compare/$live...$sha" --jq .status)',
                         'relation=$(gh api "repos/$GITHUB_REPOSITORY/compare/$live...$sha" --jq .status || true)'),
            text.replace("              behind)\n", "              behind|diverged)\n"),
            text.replace("          persist-credentials: false\n", ""),
            text.replace("      - name: Deploy to Cloudflare Pages\n        if: steps.pick.outputs.sha != ''\n",
                         "      - name: Deploy to Cloudflare Pages\n"),
        ):
            with self.subTest():
                self.assert_rejected(check_web, mutated)

    def test_every_other_workflow_is_read_only(self):
        names = sorted(path.name for path in WORKFLOWS.glob("*.yml") if path.name not in ("release.yml", "web-pages.yml"))
        self.assertEqual(names, ["ci.yml", "goldens.yml", "opencode-smoke.yml", "v2-deferred-web.yml",
                                 "v2-device-reliability.yml", "v2-owner-preview.yml"])
        for name in names:
            with self.subTest(name=name):
                text = read(name)
                check_read_only(name, text)
                self.assert_rejected(check_read_only, name, text.replace("permissions:\n  contents: read\n", "", 1))
                self.assert_rejected(check_read_only, name, text + "\n      - run: gh release upload x y\n")

    def test_the_smoke_tag_filter_skips_betas(self):
        # GitHub matches tag filters against the whole ref name.
        pattern = re.search(r'tags:\n\s+- "([^"]+)"', read("opencode-smoke.yml")).group(1)
        regex = "^" + pattern.replace(".", r"\.").replace("[0-9]+", "[0-9]+") + "$"
        self.assertIsNone(re.match(regex, "v2.0.0-beta.1"))
        self.assertIsNotNone(re.match(regex, "v2.0.0"))

    def test_make_targets_guard_legacy_builds_and_cut_only_beta_or_stable(self):
        text = (ROOT / "Makefile").read_text(encoding="utf-8")
        check_makefile(text)
        for mutated in (
            text + "\nweb:\n\tflutter build web\n",
            text.replace('if [ "$(V)" = "beta" ]', 'if [ -z "$(V)" ]'),
            text.replace("\t\tpython3 tool/release/cut_beta.py", "\t\tgit push --follow-tags; python3 tool/release/cut_beta.py"),
        ):
            with self.subTest():
                self.assert_rejected(check_makefile, mutated)

    def test_the_changelog_keeps_only_stable_headings_for_installed_v1_apps(self):
        # Installed CodeWalk 1 apps parse main's CHANGELOG.md and reject any
        # other release heading (release_history_service.dart on v1).
        headings = re.findall(r"^##(?:\s.*)?$", (ROOT / "CHANGELOG.md").read_text(encoding="utf-8"), re.M)
        self.assertTrue(headings)
        for heading in headings:
            with self.subTest(heading=heading):
                self.assertRegex(heading, r"^## v\d+\.\d+\.\d+ - \d{4}-\d{2}-\d{2}$")

    def test_make_release_refuses_every_unsupported_cut_before_any_change(self):
        for value in ("patch", "minor", "major", ""):
            with self.subTest(value=value):
                result = subprocess.run(["make", "-s", "-C", str(ROOT), "release", f"V={value}"],
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("V=beta|stable", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
