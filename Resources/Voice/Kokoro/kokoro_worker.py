"""Kokoro BF16: intact sentences, then acknowledged PCM packets."""
import sys
from pathlib import Path
sys.path.append(str(Path(__file__).resolve().parent.parent))
from local_speech_protocol import main, SentenceTooLongError

VOICES = {"af_heart", "af_bella", "am_adam", "bf_emma", "bm_george"}
MAX_PHONEMES = 510


def sentence_phonemes(pipeline, text):
    """Validate before inference; never let pipeline chunk or truncate text.

    en_tokenize applies Kokoro's American phoneme substitutions. It must return
    exactly one span covering all tokens; a second span signals an oversized
    sentence, not permission to emit its first half.
    """
    _, tokens = pipeline.g2p(text)
    spans = list(pipeline.en_tokenize(tokens))
    if len(spans) != 1 or len(spans[0][1]) > MAX_PHONEMES:
        raise SentenceTooLongError("sentence exceeds phoneme context")
    phonemes = spans[0][1]
    if not phonemes:
        raise ValueError("empty phoneme input")
    return phonemes


def validate_frontend():
    from importlib.metadata import version
    import spacy.util
    # Misaki would invoke spacy.cli.download for a missing English model.
    # Provisioning belongs to explicit setup, never an interactive request.
    if (version("misaki") != "0.9.4" or version("en-core-web-sm") != "3.8.0"
            or not spacy.util.is_package("en_core_web_sm")):
        raise ValueError("English frontend not installed")


def load(path, arguments):
    from importlib.metadata import version
    if version("mlx-audio") != "0.5.9" or len(arguments) != 1 or arguments[0] not in VOICES:
        raise ValueError("unsupported configuration")
    validate_frontend()
    import mlx.core as mx
    import numpy as np
    from mlx.utils import tree_flatten
    from mlx_audio.tts.utils import load_model
    from mlx_audio.tts.models.kokoro.pipeline import KokoroPipeline
    mx.set_cache_limit(256 * 1024 * 1024)
    # Published config lacks model_type; installation paths need not contain
    # "kokoro". Select the architecture explicitly instead of inferring a name.
    model = load_model(path, lazy=False, model_type="kokoro", model_name_parts=["kokoro"])
    model.set_dtype(mx.bfloat16)
    mx.eval(model.parameters())
    if model.sample_rate != 24000 or any(v.dtype != mx.bfloat16 for _, v in tree_flatten(model.parameters())):
        raise ValueError("unsupported model")
    voice = str(path / "voices" / (arguments[0] + ".safetensors"))
    pipeline = KokoroPipeline(lang_code=arguments[0][0], model=model, repo_id=str(path))
    pipeline.load_voice(voice)
    pipeline.voices[voice] = pipeline.voices[voice].astype(mx.bfloat16)
    mx.eval(pipeline.voices[voice])
    mx.synchronize()

    class Backend:
        maximum_text_scalars = 6000
        sentence_only = True
        @staticmethod
        def normalize(text):
            return text

        @staticmethod
        def generate(text):
            # Raw phonemes are checked by generate_from_tokens too. Unlike the
            # ordinary pipeline(text) entry point, this path cannot silently
            # chunk a sentence or truncate an unexpectedly oversized span.
            phonemes = sentence_phonemes(pipeline, text)
            for result in pipeline.generate_from_tokens(phonemes, voice=voice, speed=1.0):
                mx.eval(result.audio)
                mx.synchronize()
                yield np.asarray(result.audio, dtype=np.float32)

        @staticmethod
        def completed():
            mx.synchronize()
            # Keep the measured bounded allocator cache warm between phrases.
    return Backend()


if __name__ == "__main__":
    main(load)
