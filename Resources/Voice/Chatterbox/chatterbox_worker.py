"""Existing Turbo 4-bit backend; native audio streaming is preserved."""
import sys
from pathlib import Path
sys.path.append(str(Path(__file__).resolve().parent.parent))
from local_speech_protocol import main, prepare_text


def load(path, arguments):
    import json
    from importlib.metadata import version
    if version("mlx-audio") != "0.5.9" or arguments:
        raise ValueError("unsupported runtime")
    import mlx.core as mx
    import numpy as np
    from mlx_audio.tts.utils import load_model
    from mlx_audio.tts.models.chatterbox_turbo.chatterbox_turbo import punc_norm
    config = json.loads((path / "config.json").read_text())
    if config.get("model_type") != "chatterbox_turbo" or config.get("quantization", {}).get("bits") != 4:
        raise ValueError("expected Turbo 4-bit")
    mx.set_cache_limit(256 * 1024 * 1024)
    model = load_model(path, lazy=False)
    mx.synchronize()
    if model.sample_rate != 24000 or model.tokenizer is None or model._conds is None:
        raise ValueError("incomplete model")

    class Backend:
        normalize = staticmethod(punc_norm)

        @staticmethod
        def generate(text):
            for result in model.generate(text=text, stream=True, streaming_interval=0.5, split_pattern=None):
                mx.eval(result.audio)
                yield np.asarray(result.audio, dtype=np.float32)

        @staticmethod
        def completed():
            mx.synchronize()
            mx.clear_cache()
    return Backend()


if __name__ == "__main__":
    main(load)
