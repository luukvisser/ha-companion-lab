# Python with a websocket client, for the CDP tools (tools/cdp/*.py) and the Home Assistant API
# scripts (setup/*.py, video/*.py). Built by setup/build-images.sh as `ha-companion-lab-py`.
# The base is pinned by digest (a multi-arch index); the one package by version and wheel hash.
FROM python:3.13-alpine@sha256:9ef1a599f863231c3d91e941389bfdc4a2d6070557243d54df1a4e57015b960e
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir --require-hashes --no-deps -r /tmp/requirements.txt && rm /tmp/requirements.txt
# Every run passes -u with the caller's uid (lib.sh, setup/, video/); this only keeps a run without
# it from being root.
USER 65534:65534
