"""Qwen3-TTS subprocess. Standard output is reserved for its local JSON protocol."""
import base64
import json
import os
import sys
from contextlib import redirect_stdout


def main():
    transport = sys.stdout

    def send(value):
        print(json.dumps(value), file=transport, flush=True)

    with redirect_stdout(sys.stderr):
        import numpy as np
        import torch
        from qwen_tts import Qwen3TTSModel

        torch.set_num_threads(min(6, os.cpu_count() or 1))
        device = "cuda:0" if torch.cuda.is_available() else "cpu"
        dtype = torch.bfloat16 if device.startswith("cuda") or os.getenv("JARVIS_REFERENCE_BF16") == "1" else torch.float32
        model = Qwen3TTSModel.from_pretrained(sys.argv[1], device_map=device, dtype=dtype,
                                              attn_implementation="sdpa", local_files_only=True)
        voice = model.create_voice_clone_prompt(ref_audio=sys.argv[2], x_vector_only_mode=True)
        send({"ready": True})
        for line in sys.stdin:
            try:
                text = json.loads(line)["text"]
                if not isinstance(text, str) or not text.strip() or len(text) > 1600:
                    raise ValueError("Invalid text")
                with torch.inference_mode():
                    waves, rate = model.generate_voice_clone(text=text, language="French", voice_clone_prompt=voice,
                                                             max_new_tokens=192)
                waveform = np.asarray(waves[0])
                if waveform.size == 0 or not np.isfinite(waveform).all():
                    raise ValueError("Invalid audio")
                pcm = (waveform.clip(-1, 1) * 32767).astype("<i2").tobytes()
                send({"pcm": base64.b64encode(pcm).decode("ascii"), "rate": int(rate)})
            except (KeyError, ValueError, RuntimeError):
                send({"error": "Échec de la synthèse."})


if __name__ == "__main__":
    main()
