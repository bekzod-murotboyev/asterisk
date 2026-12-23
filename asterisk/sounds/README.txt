Put custom prompts here (8 kHz, 16-bit, mono WAV).

ivr-greeting.wav  -> if present, played by the IVR (5000) instead of the built-in prompts.
                     Example: "Thank you for calling. For sales press 1, for support press 2."

Convert with: sox input.mp3 -r 8000 -c 1 -b 16 ivr-greeting.wav
