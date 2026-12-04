"""Email today's digest to Matias. Runs on fac5 (dell3 cannot reach the mail relay).

The home directory is shared, so fac5 reads the file dell3's run.sh wrote.
The recipient is fixed here; no model is involved in sending.

Usage: send_digest.py [YYYY-MM-DD]   (default: today, US Central)
"""
import datetime
import os
import subprocess
import sys
from email.message import EmailMessage
from zoneinfo import ZoneInfo

TO = "matias.delgadino@utexas.edu"
REPO = os.path.dirname(os.path.abspath(__file__))

day = sys.argv[1] if len(sys.argv) > 1 else datetime.datetime.now(ZoneInfo("America/Chicago")).strftime("%Y-%m-%d")
path = os.path.join(REPO, "digests", f"{day}.md")

if os.path.exists(path) and os.path.getsize(path) > 0:
    text = open(path, encoding="utf-8").read()
    subject = f"To-do digest {day}"
    if text.lstrip().startswith("AUTH FAILED"):
        subject = f"[AUTH FAILED] To-do digest {day}"
else:
    text = (f"No digest file was found for {day} ({path}).\n\n"
            "The 7:00 job on dell3 did not run or did not finish. "
            "Check ~/work/daily-digest/logs/run.log and logs/cron.log on dell3.\n")
    subject = f"[MISSING] To-do digest {day}"

html = subprocess.run(
    ["pandoc", "-f", "gfm", "-t", "html"],
    input=text, capture_output=True, text=True, check=True,
).stdout

msg = EmailMessage()
msg["To"] = TO
# Replies go to Matias's own mailbox, where the next run reads them as
# instructions (prompt.md step 0 searches in:sent subject:"To-do digest").
msg["Reply-To"] = TO
msg["Subject"] = subject
msg.set_content(text)
msg.add_alternative(
    '<div style="font-family:Arial,Helvetica,sans-serif;font-size:14px;'
    'line-height:1.45;color:#222;max-width:720px">' + html + "</div>",
    subtype="html",
)

result = subprocess.run(["/usr/sbin/sendmail", "-t"], input=msg.as_bytes(), timeout=120)
print(f"{datetime.datetime.now():%F %T} sent={result.returncode == 0} to={TO} subject={subject!r}")
sys.exit(result.returncode)
