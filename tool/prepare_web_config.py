"""Generate Flutter web defines from public application settings."""
import argparse
import base64
import binascii
import json
from pathlib import Path

PRODUCTION_SETTINGS = (
    "SUPABASE_URL",
    "SUPABASE_ANON_KEY",
    "POWERSYNC_URL",
)
STAGING_SETTINGS = {
    "SUPABASE_URL": "DEBUG_SUPABASE_URL",
    "SUPABASE_ANON_KEY": "DEBUG_SUPABASE_ANON_KEY",
    "POWERSYNC_URL": "POWERSYNC_DEBUG_URL",
}


def dotenv_value(value):
    value = value.strip()
    if value.startswith(("'", '"')):
        return value[1:].split(value[0], 1)[0]
    return value.split(" #", 1)[0].strip()


def is_public_key(key):
    if key.startswith("sb_publishable_"):
        return True
    try:
        _, payload, _ = key.split(".")
        claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        return claims.get("role") == "anon"
    except (ValueError, AttributeError, binascii.Error):
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("environment", choices=("production", "staging"))
    environment = parser.parse_args().environment
    settings = (
        STAGING_SETTINGS if environment == "staging"
        else {name: name for name in PRODUCTION_SETTINGS}
    )
    source = Path("keys.env")
    if not source.is_file():
        raise SystemExit("Create keys.env with the Supabase and PowerSync settings.")

    values = {}
    for line in source.read_text(encoding="utf-8").splitlines():
        name, _, value = line.partition("=")
        name = name.strip()
        if name in settings.values():
            values[name] = dotenv_value(value)

    missing = [name for name in settings.values() if not values.get(name)]
    if missing:
        raise SystemExit("Set these staging values in keys.env: " + ", ".join(missing))
    key_name = settings["SUPABASE_ANON_KEY"]
    if not is_public_key(values[key_name]):
        raise SystemExit(f"{key_name} must be a publishable or legacy anon key.")

    config = {name: values[source_name] for name, source_name in settings.items()}
    output = Path(f".dart_tool/splizz-web-{environment}.json")
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps(config) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
