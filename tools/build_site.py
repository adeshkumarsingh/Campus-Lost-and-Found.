from pathlib import Path
from shutil import copy2

root = Path(__file__).resolve().parent.parent
output = root / "dist"
pages = {
    "index.html", "search.html", "lost-listings.html", "report-lost.html",
    "report-found.html", "claim.html", "cctv-review.html", "dashboard.html",
    "staff.html", "login.html", "signup.html", "admin-login.html",
    "appointed-admin-login.html", "security-official-login.html", "profile.html",
    "reset-password.html",
}
assets = {"styles/layout.css"} | {
    "scripts/" + name for name in (
        "auth.js", "campus-reports.js", "campus-features.js", "profile-menu.js",
        "profile-mobile.js", "password-reset.js", "supabase-config.js", "workflow.js",
    )
}
files = pages | assets
directories = {parent.as_posix() for name in files for parent in Path(name).parents if parent.as_posix() != "."}
if output.is_symlink():
    raise SystemExit("Deployment output must be a regular directory.")
if output.exists():
    for existing in output.rglob("*"):
        relative = existing.relative_to(output).as_posix()
        if existing.is_symlink() or relative not in (directories if existing.is_dir() else files):
            raise SystemExit(f"Unexpected deployment output: {relative}. Move it out of dist and build again.")

for name in sorted(files):
    destination = output / name
    destination.parent.mkdir(parents=True, exist_ok=True)
    copy2(root / name, destination)

config = output / "scripts/supabase-config.js"
with config.open("a", encoding="utf-8") as stream:
    stream.write('\nwindow.campusSupabase.production = true;\n')
print(f"Built {len(files)} public files in {output}")
