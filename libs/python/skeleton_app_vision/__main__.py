import argparse
import json
import logging
import sys

from .client import report
from .collector import collect


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="skeleton-app-vision", description="Sends the inventory of this Python environment."
    )
    parser.add_argument("--env", help='environment to report (default: SKELETON_APP_VISION_ENV or "production")')
    parser.add_argument("--dry-run", action="store_true", help="only print the inventory")
    parser.add_argument("--strict", action="store_true", help="exit with an error if it cannot send")
    args = parser.parse_args(argv)
    logging.basicConfig(format="%(message)s")

    if args.dry_run:
        print(json.dumps(collect(args.env), indent=2))
        return 0
    if report(environment=args.env):
        print("skeleton-app-vision: inventory sent")
        return 0
    print("skeleton-app-vision: inventory not sent", file=sys.stderr)
    return 1 if args.strict else 0


if __name__ == "__main__":
    sys.exit(main())
