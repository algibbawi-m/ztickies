#!/bin/bash
# Makes the dictation check's fixtures, written once and committed, so a check never runs `say` and always
# hears the same words. Debug only: Release builds leave both files out (project.yml).
#   dictation-check.m4a       one short sentence ("buy", "milk", "eggs", "home" are checked).
#   dictation-check-long.m4a  about 40 s of notes, for the built-in engine's window: the check finds the 16
#                             marker words below in the sticky, each once, in this order.
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixtures="$project_root/App/Debug/Fixtures"
mkdir -p "$fixtures"

short="Buy milk and eggs on the way home."
long="Monday, call the plumber about the kitchen tap. Then pick up the parcel from the post office before lunch. On Tuesday, book a table at the Italian restaurant. Remember to renew the library books and buy a birthday card. Wednesday is the dentist in the afternoon. After that, collect the dry cleaning and fill the car with petrol. On Thursday, send the invoice to the landlord and water the tomatoes in the garden. On Friday evening, pack the tent, the torch and the sleeping bags for the camping trip."
# The markers, in order, each once in the script above. App/Debug/DictationCheck.swift has the same list.
# markers: plumber kitchen parcel restaurant library birthday dentist cleaning petrol invoice landlord tomatoes garden tent torch camping

say -o "$fixtures/dictation-check.m4a" --file-format=m4af --data-format=aac "$short"
echo "Wrote $fixtures/dictation-check.m4a ($(stat -f %z "$fixtures/dictation-check.m4a") bytes)"
say -o "$fixtures/dictation-check-long.m4a" --file-format=m4af --data-format=aac --bit-rate=32000 "$long"
echo "Wrote $fixtures/dictation-check-long.m4a ($(stat -f %z "$fixtures/dictation-check-long.m4a") bytes)"

say -v Samantha -r 165 -o "$fixtures/dictation-check-formatting.m4a" --file-format=m4af --data-format=aac \
    "The slides are ready full stop new paragraph make a list first review the slides second send the invitation."

# No spoken "comma" here: on Nov 23 the built-in model heard this voice's "comma" as "Comment" once and as a
# period once (docs/DECISIONS.md). The core tests cover the comma command on the words themselves.
say -v Samantha -r 165 -o "$fixtures/dictation-check-commands.m4a" --file-format=m4af --data-format=aac \
    "Is the room ready question mark new line make a checklist call Sam next item book the room end list see you at noon."

# The tutorial's dictation step: the words the card asks for, "new list, milk, next item, eggs".
say -v Samantha -r 165 -o "$fixtures/dictation-check-tutorial.m4a" --file-format=m4af --data-format='aac ' \
    "New list, milk, next item, eggs."
