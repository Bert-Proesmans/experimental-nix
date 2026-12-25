---
name: comment-positive-active-voice
description: "Write code comments in active voice and state what the code does and why, without \"not X\" contrasts"
condition: ["(?:^|\\n)[+ \\t]*#[ \\t][^\\n]*,[ \\t]+(?:not|rather than|instead of)[ \\t]", "(?:^|\\n)[+ \\t]*#[ \\t]+(?:(?:NOTE|GOTCHA);[ \\t]+)?Not[ \\t]"]
scope: ["tool:edit(*.nu)", "tool:write(*.nu)", "tool:edit(*.nix)", "tool:write(*.nix)"]
---

Write comments in active voice and phrase them positively: say what the code does, then give the reason with `because`. Drop contrasts such as `, not at X`, `Not the X, which ...`, `rather than X` and `instead of X`. Name the actor as the subject of the sentence.

Before:
`# NOTE; The machine-id of the new host is generated here, not at its first boot: systemd-creds binds the host encryption key to it, and nixos-install writes it into the boot entries.`

After:
`# NOTE; The machine-id of the new host is generated here because systemd-creds binds the host encryption key to it, and nixos-install writes it into the boot entries.`

Rewrite the comment along these lines and reissue the edit. Leave existing comments outside the change alone, and keep prohibitions in `WARN;` comments where the prohibition itself is the message.