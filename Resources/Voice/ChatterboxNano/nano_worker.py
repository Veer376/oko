"""Official Nano CPU backend. It does not support native audio streaming."""
import sys
from pathlib import Path
sys.path.append(str(Path(__file__).resolve().parent.parent))
from local_speech_protocol import main


def load(path, arguments):
    from importlib.metadata import version
    if version("chatterbox-tts") != "0.1.7" or version("torch") != "2.6.0" or arguments:
        raise ValueError("unsupported runtime")
    import torch
    torch.set_num_threads(4)
    torch.set_num_interop_threads(1)
    from chatterbox.tts_turbo import ChatterboxTurboTTS, punc_norm
    model = ChatterboxTurboTTS.from_local(path, device="cpu", nano=True)
    if model.sr != 24000 or model.conds is None:
        raise ValueError("incomplete model")

    class Backend:
        normalize = staticmethod(punc_norm)

        @staticmethod
        def generate(text):
            with torch.inference_mode():
                yield model.generate(text).detach().cpu().float().numpy()

        @staticmethod
        def completed():
            pass
    return Backend()


if __name__ == "__main__":
    main(load)
