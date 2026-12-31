# skeleton-app-vision (Python)

Sends your application's inventory (installed packages, Python, OpenSSL and Linux packages) to a
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision) server, which tells you what is
vulnerable. Only names and versions. No dependencies.

[Português](README.pt-BR.md)

```bash
pip install skeleton-app-vision
```

Create a **Python** application in the server's Tokens screen and set:

```bash
SKELETON_APP_VISION_URL=https://vision.example.com
SKELETON_APP_VISION_TOKEN=avt_...
SKELETON_APP_VISION_ENV=production   # optional
```

Call it once when the application starts. It runs in the background and never raises:

```python
import skeleton_app_vision

skeleton_app_vision.report_in_background()
```

Or without touching the code, before starting the application:

```bash
skeleton-app-vision            # --dry-run only prints, --strict fails when it cannot send
```

Run it where the application runs (the same virtualenv and container): that is what it inventories.
