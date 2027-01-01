"""Make one call to Amethyst Mod Manager's headless service.

usage: amethyst-rpc METHOD [PARAMS_JSON | -]
       amethyst-rpc login

Starts the service, makes the call and, if it began a job, follows that job to
the end. The result is printed to stdout as JSON; progress goes to stderr.
Exits 1 if the call or its job failed.

`amethyst-rpc system.schema.get` lists every method.
"""

import json
import select
import subprocess
import sys

FINAL = {"succeeded", "failed", "cancelled"}


class RpcError(Exception):
    pass


def log(message):
    print(message, file=sys.stderr, flush=True)


class Service:
    def __init__(self):
        self.process = subprocess.Popen(
            ["amethyst-mod-manager-cli", "headless", "--stdio"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self.request_id = 0
        self.call("system.handshake", {"protocol_version": 1})

    def call(self, method, params=None):
        self.request_id += 1
        request = {
            "jsonrpc": "2.0",
            "id": self.request_id,
            "method": method,
            "params": params or {},
        }
        self.process.stdin.write(json.dumps(request) + "\n")
        line = self.process.stdout.readline()
        if not line:
            raise RpcError({"message": "the service exited unexpectedly"})
        response = json.loads(line)
        if "error" in response:
            raise RpcError(response["error"])
        return response["result"]

    def follow(self, job_id):
        sequence = 0
        phase = None
        while True:
            page = self.call(
                "jobs.events",
                {"job_id": job_id, "after": sequence, "wait_ms": 1000},
            )
            sequence = page["next_sequence"]
            for event in page["events"]:
                if event["type"] == "log":
                    log(event["message"])
                elif event["type"] == "progress":
                    # one line per phase, not one per file
                    if event.get("phase") != phase:
                        phase = event.get("phase")
                        log(f"[{phase}]")
                elif event["type"] == "state":
                    log(f"[{event['state']}]")
                    if event["state"] == "waiting_for_input":
                        job = self.call("jobs.get", {"job_id": job_id})["job"]
                        log(json.dumps(job.get("waiting_for"), indent=2))
            if page["complete"]:
                return self.call("jobs.get", {"job_id": job_id})["job"]

    def close(self):
        # the service finishes any accepted job before it exits
        self.process.stdin.close()
        self.process.wait()


def run(service, method, params):
    result = service.call(method, params)
    job = result.get("job") if isinstance(result, dict) else None
    # jobs.get and friends also return a job, but not one to follow
    if method.startswith("jobs.") or not job or job["state"] in FINAL:
        print(json.dumps(result, indent=2))
        return 0

    # e.g. browser_url, which the user has to open before the job can finish
    extra = {key: value for key, value in result.items() if key != "job"}
    if extra:
        log(json.dumps(extra, indent=2))
    try:
        job = service.follow(job["id"])
    except KeyboardInterrupt:
        try:
            service.call("jobs.cancel", {"job_id": job["id"]})
        except RpcError:
            log("this job can't be cancelled; waiting for it to finish")
        job = service.follow(job["id"])
    if job["state"] == "succeeded":
        print(json.dumps(job["result"], indent=2))
        return 0
    print(json.dumps({"state": job["state"], "error": job["error"]}, indent=2))
    return 1


def login(service):
    started = service.call("nexus.auth.login.start", {"open_browser": False})
    log("Open this in a browser and approve it:\n")
    log(started["login"]["authorize_url"])
    log("\nIf the browser is on another machine, its redirect to localhost")
    log("fails. Use \"Having issues?\" on the Nexus page, then paste the code")
    log("here and press enter.")
    inputs = [sys.stdin]
    while True:
        ready, _, _ = select.select(inputs, [], [], 2)
        if ready:
            line = sys.stdin.readline()
            if not line:
                inputs = []
            elif line.strip():
                service.call(
                    "nexus.auth.login.submit_code", {"code": line.strip()}
                )
        state = service.call("nexus.auth.get")["login"]["state"]
        if state in FINAL:
            log(f"login {state}")
            return 0 if state == "succeeded" else 1


def main():
    args = sys.argv[1:]
    if not 1 <= len(args) <= 2 or args[0] in ("-h", "--help"):
        log(__doc__.strip())
        return 0 if args[:1] in (["-h"], ["--help"]) else 2
    params = {}
    if len(args) == 2:
        text = sys.stdin.read() if args[1] == "-" else args[1]
        try:
            params = json.loads(text)
        except json.JSONDecodeError as error:
            log(f"PARAMS_JSON isn't valid JSON: {error}")
            return 2

    service = Service()
    try:
        if args[0] == "login":
            return login(service)
        return run(service, args[0], params)
    except RpcError as error:
        print(json.dumps({"error": error.args[0]}, indent=2))
        return 1
    finally:
        service.close()


sys.exit(main())
