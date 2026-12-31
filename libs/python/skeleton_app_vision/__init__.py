"""Sends skeleton-app-vision the inventory of a Python application.

Only names and versions: never code, configuration or environment variables.
"""

from .client import report, report_in_background
from .collector import collect

__version__ = "0.1.0"
__all__ = ["collect", "report", "report_in_background"]
