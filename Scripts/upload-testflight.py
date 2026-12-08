#!/usr/bin/env python3
"""Require both successful process exit and explicit Apple transfer acceptance."""
import re, subprocess, sys
def accepted(code, output):
    if code != 0 or re.search(r"UPLOAD FAILED|Validation failed|ERROR:|\bNSUnderlyingError\b", output, re.I):
        return False
    return bool(re.search(r"UPLOAD SUCCEEDED\b|No errors uploading\b", output, re.I))
def main():
    proc = subprocess.run(["xcrun","altool",*sys.argv[1:]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(proc.stdout, end="")
    if not accepted(proc.returncode, proc.stdout):
        raise SystemExit("Apple upload not confirmed; refusing false success")
    print("Apple transfer acceptance confirmed; processing is separate.")
if __name__ == "__main__":
    main()
