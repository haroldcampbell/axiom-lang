import json
import subprocess


def call(executable, value):
    completed = subprocess.run(
        [executable],
        input=json.dumps({"value": value}, separators=(",", ":")) + "\n",
        text=True,
        capture_output=True,
        check=True,
    )
    # Axiom's native wrapper prints the entry status after program output.
    lines = completed.stdout.splitlines()
    return json.loads(lines[0])["result"]
