#!/usr/bin/env bash
# Exercise the published package API from a separate declared consumer root.
set -euo pipefail
[[ $# == 1 && $1 == /* && -x $1 ]] || { echo 'usage: replay-package-consumer.sh ABSOLUTE_ADAPTER' >&2; exit 64; }
adapter=$1
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
package="$fixture/dependencies/spin"

copy_package() {
  local checkout=$1 destination=$2
  mkdir -p "$destination"
  git -C "$checkout" archive HEAD .atto.pkg.toml src | tar -xf - -C "$destination"
}
copy_package "$root" "$package"
copy_package "$root/dependencies/http-routing" "$package/dependencies/http-routing"
copy_package "$root/dependencies/otel" "$package/dependencies/otel"
mkdir -p "$fixture/src"
cat > "$fixture/.atto.pkg.toml" <<'TOML'
schema_version = "1"
[package]
name = "@atto-poc.spin.consumer"
version = "0.1.0"
[dependencies]
"@atto-lang.web.spin" = { path = "dependencies/spin" }
[source]
roots = ["src"]
import_paths = []
[entrypoints]
main = "src/main.atto"
TOML
cat > "$fixture/src/main.atto" <<'ATTO'
import module spin from pkg "@atto-lang.web.spin/spin";
import module spin_html from pkg "@atto-lang.web.spin/html";

define class ConsumerHook implements spin.Middleware as
  pub handle(borrow! mut HttpExchange request): bool { return true; }
end

pub routine main(): void {
  val builder = spin.builder();
  builder.use(new ConsumerHook()).unwrap();
  val text = spin_html.Html.text("<Atto>");
  val page = spin_html.Html.h1(text);
  if builder.build().is_ok() && page.markup() eq "<h1>&lt;Atto&gt;</h1>" do
    stdio.println("SPIN_PACKAGE_CONSUMER_PASS");
  fi
  return;
}
ATTO
"$adapter" --check --platform=server "$fixture/src/main.atto"
output="$("$adapter" --platform=server "$fixture/src/main.atto")"
[[ $output == SPIN_PACKAGE_CONSUMER_PASS ]] || { echo "Unexpected package consumer output: $output" >&2; exit 1; }
printf '%s\n' "$output"
