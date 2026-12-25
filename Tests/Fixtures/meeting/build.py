"""Speaks script.json with the voices of macOS: me.wav (microphone), others.wav (system sound), truth.json (who when)."""
import array, json, pathlib, subprocess, sys, tempfile, wave
from concurrent.futures import ThreadPoolExecutor
here = pathlib.Path(__file__).parent
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
script = json.loads((here / "script.json").read_text())
work = pathlib.Path(tempfile.mkdtemp())
def speak(item):
    index, (who, text) = item
    path = work / f"{index}.wav"
    subprocess.run(["say", "-v", script["voices"][who], "-o", path, "--data-format=LEI16@16000", text], check=True)
    with wave.open(str(path)) as file: return array.array("h", file.readframes(file.getnframes()))
with ThreadPoolExecutor(4) as pool: spoken = list(pool.map(speak, enumerate(script["lines"])))
gap, position, truth = 8000, 16000, []
total = 32000 + sum(len(s) + gap for s in spoken)
tracks = {"me": array.array("h", bytes(2 * total)), "others": array.array("h", bytes(2 * total))}
for (who, text), sound in zip(script["lines"], spoken):
    tracks["me" if who == script["me"] else "others"][position:position + len(sound)] = sound
    truth.append({"speaker": who, "start": position / 16000, "end": (position + len(sound)) / 16000, "text": text})
    position += len(sound) + gap
for name, samples in tracks.items():
    with wave.open(str(out / f"{name}.wav"), "wb") as file:
        file.setnchannels(1); file.setsampwidth(2); file.setframerate(16000); file.writeframes(samples.tobytes())
(out / "truth.json").write_text(json.dumps(truth, ensure_ascii=False, indent=1))
print(f"{total / 16000:.0f} s, {len(truth)} turns")
