# Kindle Anki sync: study your Anki decks on a Kindle, with the reviews
# entered here and sent on by Anki's own sync.
# Copyright (c) 2026 yizhixiaoheigou. License: AGPL-3.0-or-later.
try:
    from aqt import mw
except ImportError:  # tests use the modules without Anki's window
    mw = None

if mw is not None:
    from . import gui

    gui.setup()
