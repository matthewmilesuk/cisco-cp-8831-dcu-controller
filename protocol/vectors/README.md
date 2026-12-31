# Shared test packets

`pattern.pbm` is a picture with every edge different. `packets.txt` is what
the original driver sends for it, plus the settings, one packet a line in hex.
The Python and Swift drivers are both tested against these files, so they
cannot drift apart.
