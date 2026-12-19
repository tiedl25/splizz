"""Generate Flutter web defines from the public staging settings."""
import base64
import binascii
import json
from pathlib import Path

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
    source = Path("keys.env")
    if not source.is_file():
        raise SystemExit("Create keys.env with the staging Supabase and PowerSync settings.")

    staging = {}
    for line in source.read_text(encoding="utf-8").splitlines():
        name, _, value = line.partition("=")
        name = name.strip()
        if name in STAGING_SETTINGS.values():
            staging[name] = dotenv_value(value)

    missing = [name for name in STAGING_SETTINGS.values() if not staging.get(name)]
    if missing:
        raise SystemExit("Set these staging values in keys.env: " + ", ".join(missing))
    if not is_public_key(staging["DEBUG_SUPABASE_ANON_KEY"]):
        raise SystemExit("DEBUG_SUPABASE_ANON_KEY must be a publishable or legacy anon key.")

    config = {name: staging[source_name] for name, source_name in STAGING_SETTINGS.items()}
    output = Path(".dart_tool/splizz-web-staging.json")
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps(config) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
