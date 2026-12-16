"""Unit tests for scripts/bedrock-retention.sh against stub aws and curl commands.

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

# Both stubs record each call as one JSON line in calls.jsonl and keep the
# mode per "<region>/<endpoint>" in modes.json.
AWS_STUB = textwrap.dedent(
    """\
    #!{python}
    import json, os, pathlib, sys
    state = pathlib.Path(os.environ["STUB_DIR"])
    args = sys.argv[1:]
    with open(state / "calls.jsonl", "a") as log:
        log.write(json.dumps({{
            "tool": "aws",
            "args": args,
            "key": os.environ.get("AWS_ACCESS_KEY_ID", ""),
            "profile_env": os.environ.get("AWS_PROFILE", ""),
            "region_env": os.environ.get("AWS_REGION", ""),
            "default_region_env": os.environ.get("AWS_DEFAULT_REGION", ""),
        }}) + "\\n")
    region = args[args.index("--region") + 1]
    key = region + "/bedrock-runtime"
    modes_path = state / "modes.json"
    modes = json.loads(modes_path.read_text())
    denied = os.environ.get("STUB_DENY", "")
    if "sts" in args and "assume-role" in args:
        print(json.dumps({{"Credentials": {{"AccessKeyId": "ASIASTUB", "SecretAccessKey": "role-secret", "SessionToken": "role-token"}}}}))
    elif "configure" in args and "export-credentials" in args:
        creds = {{"Version": 1, "AccessKeyId": "AKIACHAIN", "SecretAccessKey": "chain-secret"}}
        if os.environ.get("STUB_CHAIN_TOKEN", "") != "":
            creds["SessionToken"] = os.environ["STUB_CHAIN_TOKEN"]
        print(json.dumps(creds))
    elif "get-trusted-access-program" in args:
        zdr = os.environ.get("STUB_ZDR", "enabled")
        if zdr == "error":
            sys.stderr.write("An error occurred (InternalServerException) when calling the GetTrustedAccessProgram operation: stub\\n")
            sys.exit(254)
        print(json.dumps({{"programId": "openai-zdr", "status": zdr}}))
    elif "get-account-data-retention" in args:
        if region == denied:
            sys.stderr.write("An error occurred (AccessDeniedException) when calling the GetAccountDataRetention operation: denied by stub\\n")
            sys.exit(254)
        print(json.dumps({{"mode": modes.get(key, "inherit")}}))
    elif "put-account-data-retention" in args:
        mode = args[args.index("--mode") + 1]
        if os.environ.get("STUB_PUT_IGNORED") != "1":
            modes[key] = mode
            modes_path.write_text(json.dumps(modes))
        print(json.dumps({{"mode": mode}}))
    else:
        sys.stderr.write("stub: unexpected call %r\\n" % args)
        sys.exit(2)
    """
)

# A stub curl that understands the flags the script uses: --config - (read
# from stdin), --aws-sigv4, -X, -H, --data-binary, --output, --write-out.
CURL_STUB = textwrap.dedent(
    """\
    #!{python}
    import json, os, pathlib, re, sys
    state = pathlib.Path(os.environ["STUB_DIR"])
    args = sys.argv[1:]
    config = sys.stdin.read() if "--config" in args else ""
    user = ""
    headers = []
    for line in config.splitlines():
        match = re.match(r'^(\\w+) = "(.*)"$', line)
        if match and match.group(1) == "user":
            user = match.group(2)
        elif match and match.group(1) == "header":
            headers.append(match.group(2))
    def opt(name, default=""):
        return args[args.index(name) + 1] if name in args else default
    for index, arg in enumerate(args):
        if arg == "-H":
            headers.append(args[index + 1])
    url = args[-1]
    method = opt("-X", "GET")
    body = opt("--data-binary", None)
    with open(state / "calls.jsonl", "a") as log:
        log.write(json.dumps({{
            "tool": "curl", "args": args, "user": user, "headers": headers,
            "sigv4": opt("--aws-sigv4"), "method": method, "url": url, "body": body,
        }}) + "\\n")
    if os.environ.get("STUB_CURL_FAIL") == "1":
        sys.stderr.write("curl: (6) Could not resolve host: stub\\n")
        sys.exit(6)
    match = re.match(r"^https://bedrock-mantle\\.([a-z0-9-]+)\\.api\\.aws/v1/data_retention$", url)
    if not match:
        sys.stderr.write("stub: unexpected url %r\\n" % url)
        sys.exit(2)
    key = match.group(1) + "/bedrock-mantle"
    modes_path = state / "modes.json"
    modes = json.loads(modes_path.read_text())
    http_error = os.environ.get("STUB_MANTLE_HTTP", "")
    if http_error:
        code, payload = http_error, json.dumps({{"error": {{"message": "denied by stub", "type": "access_denied"}}}})
    elif method == "GET":
        code, payload = "200", json.dumps({{"mode": modes.get(key, "inherit")}})
    elif method == "PUT":
        mode = json.loads(body)["mode"]
        if os.environ.get("STUB_PUT_IGNORED") != "1":
            modes[key] = mode
            modes_path.write_text(json.dumps(modes))
        code, payload = "200", json.dumps({{"mode": mode}})
    else:
        code, payload = "405", "{{}}"
    pathlib.Path(opt("--output")).write_text(payload)
    sys.stdout.write(code)
    """
)


class ScriptTest(unittest.TestCase):
    def setUp(self):
        self.dir = pathlib.Path(tempfile.mkdtemp(prefix="bedrock-retention-test-"))
        bindir = self.dir / "bin"
        bindir.mkdir()
        for name, source in (("aws", AWS_STUB), ("curl", CURL_STUB)):
            stub = bindir / name
            stub.write_text(source.format(python=sys.executable))
            stub.chmod(0o755)
        (self.dir / "calls.jsonl").write_text("")
        (self.dir / "modes.json").write_text(
            json.dumps(
                {
                    "us-east-1/bedrock-runtime": "none",
                    "us-east-1/bedrock-mantle": "inherit",
                    "us-west-2/bedrock-runtime": "inherit",
                    "us-west-2/bedrock-mantle": "none",
                }
            )
        )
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

    def calls(self, tool=None):
        lines = (self.dir / "calls.jsonl").read_text().splitlines()
        records = [json.loads(line) for line in lines if line]
        return [record for record in records if tool is None or record["tool"] == tool]

    def modes(self):
        return json.loads((self.dir / "modes.json").read_text())

    def read_query(self, **overrides):
        query = {
            "regions": "us-east-1,us-west-2",
            "endpoints": "bedrock-runtime,bedrock-mantle",
            "check_openai_zdr": "true",
            "role_arn": "",
            "profile": "",
            "session_name": "test",
        }
        query.update(overrides)
        return json.dumps(query)

    def set_env(self, **overrides):
        env = {"BEDROCK_RETENTION_REGION": "us-west-2", "BEDROCK_RETENTION_MODE": "none"}
        env.update(overrides)
        return env

    # read

    def test_read_prints_modes_per_region_and_endpoint(self):
        result = self.run_script("read", self.read_query())
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        self.assertTrue(all(isinstance(value, str) for value in output.values()), output)
        self.assertEqual(
            json.loads(output["modes"]),
            {
                "us-east-1/bedrock-runtime": "none",
                "us-east-1/bedrock-mantle": "inherit",
                "us-west-2/bedrock-runtime": "inherit",
                "us-west-2/bedrock-mantle": "none",
            },
        )
        self.assertFalse(any("sts" in call["args"] for call in self.calls("aws")))

    def test_read_runtime_only_makes_no_curl_call(self):
        result = self.run_script("read", self.read_query(endpoints="bedrock-runtime"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            json.loads(json.loads(result.stdout)["modes"]),
            {"us-east-1/bedrock-runtime": "none", "us-west-2/bedrock-runtime": "inherit"},
        )
        self.assertEqual(self.calls("curl"), [])
        self.assertFalse(any("export-credentials" in call["args"] for call in self.calls("aws")))

    def test_read_mantle_signs_with_sigv4(self):
        self.run_script("read", self.read_query(endpoints="bedrock-mantle"))
        curl_calls = self.calls("curl")
        self.assertEqual([call["url"] for call in curl_calls], [
            "https://bedrock-mantle.us-east-1.api.aws/v1/data_retention",
            "https://bedrock-mantle.us-west-2.api.aws/v1/data_retention",
        ])
        self.assertEqual([call["sigv4"] for call in curl_calls], [
            "aws:amz:us-east-1:bedrock-mantle",
            "aws:amz:us-west-2:bedrock-mantle",
        ])
        for call in curl_calls:
            self.assertEqual(call["method"], "GET")
            self.assertEqual(call["user"], "AKIACHAIN:chain-secret")
            # Credentials go on stdin, never on the command line.
            self.assertFalse(any("chain-secret" in arg for arg in call["args"]))
            # The chain had no session token, so no token header.
            self.assertFalse(any(header.lower().startswith("x-amz-security-token") for header in call["headers"]))

    def test_read_exports_chain_credentials_once_with_profile(self):
        self.run_script("read", self.read_query(profile="ops"))
        exports = [call for call in self.calls("aws") if "export-credentials" in call["args"]]
        self.assertEqual(len(exports), 1)
        self.assertEqual(exports[0]["args"][exports[0]["args"].index("--profile") + 1], "ops")
        self.assertEqual(exports[0]["args"][exports[0]["args"].index("--format") + 1], "process")

    def test_read_sends_chain_session_token(self):
        self.run_script("read", self.read_query(endpoints="bedrock-mantle"), {"STUB_CHAIN_TOKEN": "chain-token"})
        for call in self.calls("curl"):
            self.assertIn("x-amz-security-token: chain-token", call["headers"])
            self.assertFalse(any("chain-token" in arg for arg in call["args"]))

    def test_read_sets_both_region_variables(self):
        self.run_script("read", self.read_query())
        for call in self.calls("aws"):
            region = call["args"][call["args"].index("--region") + 1]
            self.assertEqual(call["region_env"], region)
            self.assertEqual(call["default_region_env"], region)

    def test_read_passes_profile(self):
        self.run_script("read", self.read_query(profile="ops"))
        for call in self.calls("aws"):
            self.assertIn("--profile", call["args"])
            self.assertEqual(call["args"][call["args"].index("--profile") + 1], "ops")

    def test_read_assumes_role_once_then_drops_profile(self):
        role = "arn:aws:iam::111111111111:role/BedrockRetentionRead"
        result = self.run_script("read", self.read_query(role_arn=role, profile="ops"))
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls("aws")
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--role-arn") + 1], role)
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--role-session-name") + 1], "test")
        self.assertEqual(sum("assume-role" in call["args"] for call in calls), 1)
        self.assertFalse(any("export-credentials" in call["args"] for call in calls))
        for call in calls[1:]:
            self.assertEqual(call["key"], "ASIASTUB")
            self.assertNotIn("--profile", call["args"])
            self.assertEqual(call["profile_env"], "")
        for call in self.calls("curl"):
            self.assertEqual(call["user"], "ASIASTUB:role-secret")
            self.assertIn("x-amz-security-token: role-token", call["headers"])

    def test_read_access_denied_fails_with_aws_text(self):
        result = self.run_script("read", self.read_query(), {"STUB_DENY": "us-west-2"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("us-west-2", result.stderr)
        self.assertIn("AccessDeniedException", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_read_mantle_http_error_fails_with_body(self):
        result = self.run_script("read", self.read_query(), {"STUB_MANTLE_HTTP": "403"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("HTTP 403", result.stderr)
        self.assertIn("denied by stub", result.stderr)
        self.assertIn("us-east-1", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_read_mantle_curl_failure_fails_with_curl_text(self):
        result = self.run_script("read", self.read_query(), {"STUB_CURL_FAIL": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Could not resolve host", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_read_without_regions_fails(self):
        result = self.run_script("read", self.read_query(regions=""))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no regions", result.stderr)

    # openai-zdr status

    def test_read_zdr_status_once_in_first_region(self):
        result = self.run_script("read", self.read_query(), {"STUB_ZDR": "eligible"})
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        self.assertEqual(output["openai_zdr_status"], "eligible")
        self.assertEqual(output["openai_zdr_error"], "")
        zdr_calls = [call for call in self.calls("aws") if "get-trusted-access-program" in call["args"]]
        self.assertEqual(len(zdr_calls), 1)
        args = zdr_calls[0]["args"]
        self.assertEqual(args[args.index("--program-identifier") + 1], "openai-zdr")
        self.assertEqual(args[args.index("--region") + 1], "us-east-1")

    def test_read_zdr_error_records_unavailable(self):
        result = self.run_script(
            "read", self.read_query(regions="us-gov-west-1", endpoints="bedrock-runtime"), {"STUB_ZDR": "error"}
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        output = json.loads(result.stdout)
        self.assertEqual(output["openai_zdr_status"], "unavailable")
        self.assertIn("InternalServerException", output["openai_zdr_error"])
        self.assertEqual(json.loads(output["modes"]), {"us-gov-west-1/bedrock-runtime": "inherit"})

    def test_read_zdr_skipped(self):
        result = self.run_script("read", self.read_query(check_openai_zdr="false"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["openai_zdr_status"], "not_checked")
        self.assertFalse(any("get-trusted-access-program" in call["args"] for call in self.calls("aws")))

    # set, bedrock-runtime

    def test_set_puts_and_reads_back(self):
        result = self.run_script("set", extra_env=self.set_env())
        self.assertEqual(result.returncode, 0, result.stderr)
        actions = [call["args"][call["args"].index("bedrock") + 1] for call in self.calls("aws")]
        self.assertEqual(actions, ["put-account-data-retention", "get-account-data-retention"])
        self.assertEqual(self.modes()["us-west-2/bedrock-runtime"], "none")
        self.assertEqual(self.modes()["us-east-1/bedrock-mantle"], "inherit")
        self.assertEqual(self.calls("curl"), [])

    def test_set_with_role(self):
        role = "arn:aws-us-gov:iam::111111111111:role/Admin"
        result = self.run_script(
            "set",
            extra_env=self.set_env(BEDROCK_RETENTION_REGION="us-gov-west-1", BEDROCK_RETENTION_ROLE_ARN=role),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls("aws")
        self.assertIn("assume-role", calls[0]["args"])
        self.assertEqual(calls[0]["args"][calls[0]["args"].index("--region") + 1], "us-gov-west-1")
        self.assertTrue(all(call["key"] == "ASIASTUB" for call in calls[1:]))

    def test_set_fails_when_read_back_differs(self):
        result = self.run_script("set", extra_env=self.set_env(STUB_PUT_IGNORED="1"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("read-back returned inherit", result.stderr)

    # set, bedrock-mantle

    def test_set_mantle_puts_and_reads_back(self):
        result = self.run_script(
            "set", extra_env=self.set_env(BEDROCK_RETENTION_REGION="us-east-1", BEDROCK_RETENTION_ENDPOINT="bedrock-mantle")
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        curl_calls = self.calls("curl")
        self.assertEqual([call["method"] for call in curl_calls], ["PUT", "GET"])
        self.assertEqual(json.loads(curl_calls[0]["body"]), {"mode": "none"})
        self.assertIn("Content-Type: application/json", curl_calls[0]["headers"])
        self.assertEqual(curl_calls[0]["sigv4"], "aws:amz:us-east-1:bedrock-mantle")
        self.assertEqual(self.modes()["us-east-1/bedrock-mantle"], "none")
        # The runtime setting is not touched.
        self.assertFalse(any("put-account-data-retention" in call["args"] for call in self.calls("aws")))
        self.assertIn("bedrock-mantle: mode is none", result.stderr)

    def test_set_mantle_with_role_uses_role_credentials(self):
        result = self.run_script(
            "set",
            extra_env=self.set_env(
                BEDROCK_RETENTION_ENDPOINT="bedrock-mantle",
                BEDROCK_RETENTION_ROLE_ARN="arn:aws:iam::111111111111:role/Admin",
                BEDROCK_RETENTION_PROFILE="ops",
            ),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(any("export-credentials" in call["args"] for call in self.calls("aws")))
        for call in self.calls("curl"):
            self.assertEqual(call["user"], "ASIASTUB:role-secret")
            self.assertIn("x-amz-security-token: role-token", call["headers"])

    def test_set_mantle_fails_when_read_back_differs(self):
        result = self.run_script(
            "set",
            extra_env=self.set_env(
                BEDROCK_RETENTION_REGION="us-east-1", BEDROCK_RETENTION_ENDPOINT="bedrock-mantle", STUB_PUT_IGNORED="1"
            ),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("bedrock-mantle: set none, but the read-back returned inherit", result.stderr)

    def test_set_mantle_http_error_fails_with_body(self):
        result = self.run_script(
            "set", extra_env=self.set_env(BEDROCK_RETENTION_ENDPOINT="bedrock-mantle", STUB_MANTLE_HTTP="400")
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("PUT", result.stderr)
        self.assertIn("HTTP 400", result.stderr)
        self.assertIn("denied by stub", result.stderr)

    def test_set_rejects_unknown_endpoint(self):
        result = self.run_script("set", extra_env=self.set_env(BEDROCK_RETENTION_ENDPOINT="bedrock-agent"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("BEDROCK_RETENTION_ENDPOINT", result.stderr)
        self.assertEqual(self.calls(), [])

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
