#!/usr/bin/env bash
# Runs on fac5 from cron: emails the digest that dell3 wrote at 7:00.
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin"
export TZ="America/Chicago"
umask 077
cd "$(dirname "$0")" || exit 1
mkdir -p logs
python3 -I send_digest.py "$@" >> logs/send.log 2>&1
