"""Unit tests for scripts/bedrock-retention.sh against a stub aws CLI.

Run: python -I tests/test_script.py -v
Needs bash and jq. Makes no AWS calls.
"""

import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest

REPO = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = REPO / "scripts" / "bedrock-retention.sh"

# The stub records each call (argv plus credential env) as one JSON line in
# calls.jsonl, and keeps the mode per Region in modes.json.
STUB = textwrap.dedent(
    """\
    #!{python}
    import json, os, pathlib, sys
    state = pathlib.Path(os.environ["STUB_DIR"])
    args = sys.argv[1:]
    with open(state / "calls.jsonl", "a") as log:
        log.write(json.dumps({{
            "args": args,
            "key": os.environ.get("AWS_ACCESS_KEY_ID", ""),
            "profile_env": os.environ.get("AWS_PROFILE", ""),
            "region_env": os.environ.get("AWS_REGION", ""),
            "default_region_env": os.environ.get("AWS_DEFAULT_REGION", ""),
        }}) + "\\n")
    region = args[args.index("--region") + 1]
    modes_path = state / "modes.json"
    modes = json.loads(modes_path.read_text())
    denied = os.environ.get("STUB_DENY", "")
    if "sts" in args and "assume-role" in args:
        print(json.dumps({{"Credentials": {{"AccessKeyId": "ASIASTUB", "SecretAccessKey": "s", "SessionToken": "t"}}}}))
    elif "get-account-data-retention" in args:
        if region == denied:
            sys.stderr.write("An error occurred (AccessDeniedException) when calling the GetAccountDataRetention operation: denied by stub\\n")
            sys.exit(254)
        print(json.dumps({{"mode": modes.get(region, "inherit")}}))
    elif "put-account-data-retention" in args:
        mode = args[args.index("--mode") + 1]
        if os.environ.get("STUB_PUT_IGNORED") != "1":
            modes[region] = mode
            modes_path.write_text(json.dumps(modes))
        print(json.dumps({{"mode": mode}}))
    else:
        sys.stderr.write("stub: unexpected call %r\\n" % args)
        sys.exit(2)
    """
)


class ScriptTest(unittest.TestCase):
    def setUp(self):
        self.dir = pathlib.Path(tempfile.mkdtemp(prefix="bedrock-retention-test-"))
        bindir = self.dir / "bin"
        bindir.mkdir()
        stub = bindir / "aws"
        stub.write_text(STUB.format(python=sys.executable))
        stub.chmod(0o755)
        (self.dir / "calls.jsonl").write_text("")
        (self.dir / "modes.json").write_text(json.dumps({"us-east-1": "none", "us-west-2": "inherit"}))
        jq_path = shutil.which("jq")
        if jq_path is None:
            self.skipTest("jq is not installed")
        self.env = {
            "PATH": os.pathsep.join([str(bindir), os.path.dirname(jq_path), "/usr/bin", "/bin"]),
            "STUB_DIR": str(self.dir),
            "AWS_PROFILE": "from-environment",
        }

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def run_script(self, command, stdin="", extra_env=None):
        env = dict(self.env)
        env.update(extra_env or {})
        return subprocess.run(
            ["bash", str(SCRIPT), command], input=stdin, env=env, capture_output=True, text=True, check=False
        )

    def calls(self):
        lines = (self.dir / "calls.jsonl").read_text().splitlines()
        return [json.loads(line) for line in lines if line]

    def read_query(self, **overrides):
        query = {"regions": "us-east-1,us-west-2", "role_arn": "", "profile": "", "session_name": "test"}
        query.update(overrides)
        return json.dumps(query)

    def test_read_prints_region_map(self):
        result = self.run_script("read", self.read_query())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), {"us-east-1": "none", "us-west-2": "inherit"})
        self.assertFalse(any("sts" in call["args"] for call in self.calls()))

    def test_read_sets_both_region_variables(self):
        self.run_script("read", self.read_query())
        for call in self.calls():
            region = call["args"][call["args"].index("--region") + 1]
            self.assertEqual(call["region_env"], region)
            self.assertEqual(call["default_region_env"], region)

    def test_read_passes_profile(self):
        self.run_script("read", self.read_query(profile="ops"))
        for call in self.calls():
            self.assertIn("--profile", call["args"])
            self.assertEqual(call["args"][call["args"].index("--profile") + 1], "ops")

    def test_read_assumes_role_once_then_drops_profile(self):
        role = "arn:aws:iam::111111111111:role/BedrockRetentionRead"
        result = self.run_script("read", self.read_query(role_arn=role, profile="ops"))
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--role-arn") + 1], role)
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--role-session-name") + 1], "test")
        self.assertEqual(sum("assume-role" in call["args"] for call in calls), 1)
        for call in calls[1:]:
            self.assertEqual(call["key"], "ASIASTUB")
            self.assertNotIn("--profile", call["args"])
            self.assertEqual(call["profile_env"], "")

    def test_read_access_denied_fails_with_aws_text(self):
        result = self.run_script("read", self.read_query(), {"STUB_DENY": "us-west-2"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("us-west-2", result.stderr)
        self.assertIn("AccessDeniedException", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_read_without_regions_fails(self):
        result = self.run_script("read", self.read_query(regions=""))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no regions", result.stderr)

    def test_set_puts_and_reads_back(self):
        result = self.run_script(
            "set", extra_env={"BEDROCK_RETENTION_REGION": "us-west-2", "BEDROCK_RETENTION_MODE": "none"}
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        actions = [call["args"][call["args"].index("bedrock") + 1] for call in self.calls()]
        self.assertEqual(actions, ["put-account-data-retention", "get-account-data-retention"])
        self.assertEqual(json.loads((self.dir / "modes.json").read_text())["us-west-2"], "none")

    def test_set_with_role(self):
        role = "arn:aws-us-gov:iam::111111111111:role/Admin"
        result = self.run_script(
            "set",
            extra_env={
                "BEDROCK_RETENTION_REGION": "us-gov-west-1",
                "BEDROCK_RETENTION_MODE": "none",
                "BEDROCK_RETENTION_ROLE_ARN": role,
            },
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertIn("assume-role", calls[0]["args"])
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--region") + 1], "us-gov-west-1")
        self.assertTrue(all(call["key"] == "ASIASTUB" for call in calls[1:]))

    def test_set_fails_when_read_back_differs(self):
        result = self.run_script(
            "set",
            extra_env={
                "BEDROCK_RETENTION_REGION": "us-west-2",
                "BEDROCK_RETENTION_MODE": "none",
                "STUB_PUT_IGNORED": "1",
            },
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("read-back returned inherit", result.stderr)

    def test_set_requires_region(self):
        result = self.run_script("set", extra_env={"BEDROCK_RETENTION_MODE": "none"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("BEDROCK_RETENTION_REGION", result.stderr)

    def test_unknown_command(self):
        result = self.run_script("frobnicate")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("usage", result.stderr)


if __name__ == "__main__":
    unittest.main()
