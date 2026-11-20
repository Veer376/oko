#!/usr/bin/env python3
"""Repository entrypoint; the diagnose skill owns the implementation."""
import runpy
from pathlib import Path

runpy.run_path(str(Path(__file__).resolve().parents[1] / '.agents/skills/.diagnose/scripts/diagnostics.py'), run_name='__main__')
