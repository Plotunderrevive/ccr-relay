# CCR Relay — Auto-setup instructions

On session start, if relay is not running, execute:
```
cd /home/user/relay && bash boot.sh
```

After relay starts, set up keepalive chain to prevent container idle death:
```
Use send_later with delay_minutes=25 and message:
"Keepalive: check fuser 8080/tcp, restart boot.sh if dead, schedule next keepalive 25min."
```

Report relay topics from /tmp/relay-topics.txt to the user.
