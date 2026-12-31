"""Sends the inventory. A failure here never breaks the application."""

import json
import logging
import os
import threading
import urllib.request

from .collector import collect

log = logging.getLogger("skeleton_app_vision")


def report(url=None, token=None, environment=None, timeout=10):
    """Returns `True` if the server accepted the inventory. Never raises."""
    url = (url or os.environ.get("SKELETON_APP_VISION_URL") or "").strip().rstrip("/")
    token = (token or os.environ.get("SKELETON_APP_VISION_TOKEN") or "").strip()
    if not url or not token:
        log.info("skeleton-app-vision: SKELETON_APP_VISION_URL or SKELETON_APP_VISION_TOKEN is missing")
        return False
    try:
        request = urllib.request.Request(
            url + "/api/ingest",
            data=json.dumps(collect(environment)).encode(),
            headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return 200 <= response.status < 300
    except Exception as error:  # the application must keep running
        log.warning("skeleton-app-vision: could not send the inventory: %s", error)
        return False


def report_in_background(**options):
    """Call once when the application starts."""
    thread = threading.Thread(target=report, kwargs=options, name="skeleton-app-vision", daemon=True)
    thread.start()
    return thread
