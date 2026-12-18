# PyInstaller spec for the vision worker: one executable, vision_engine
# (vision_engine.exe on Windows), holding app.py, renderer.py, analyzer.py and
# the packages in requirements.txt. CI builds it for each release; to build it
# yourself, from hub/:
#
#   python -m pip install -r requirements.txt -r requirements-build.txt
#   python -m PyInstaller --clean --noconfirm vision_engine.spec
#
# The result is dist/vision_engine. In a release folder it sits in backend/,
# next to hub.jar. When frozen, app.py writes the rendered frames to
# static/output/ next to the executable, where the hub serves them from, and
# analyzer.py reads .env from the folder above it (the release folder itself).

a = Analysis(
    ["app.py"],
    # Not used by the worker; leaving it out keeps the executable smaller.
    excludes=["tkinter"],
)

pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    a.binaries,
    a.datas,
    # Unbuffered output, so worker.log shows each request as it happens, as it
    # does when the launcher runs app.py with PYTHONUNBUFFERED=1.
    [("u", None, "OPTION")],
    name="vision_engine",
    console=True,
    upx=False,
)
