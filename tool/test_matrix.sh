#!/usr/bin/env bash
# Generates apps from the brick for each Flutter version x configuration and
# checks that they resolve, generate code, analyze cleanly and pass tests.
#
# Usage:
#   tool/test_matrix.sh                       # default versions and configs
#   VERSIONS="3.32.8 path" tool/test_matrix.sh
#   BUILD=1 tool/test_matrix.sh               # also build a debug APK
#   BUILD_IOS=1 tool/test_matrix.sh           # also build for the iOS simulator
#
# VERSIONS: Flutter versions run with `fvm spawn <version>`; `path` uses the
# `flutter` on PATH. CONFIGS: see the list below (name|architecture|state|
# api client|modules json|flavors).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSIONS="${VERSIONS:-3.32.8 3.38.10 3.44.9 3.47.9 path}"
BUILD="${BUILD:-0}"
BUILD_IOS="${BUILD_IOS:-0}"
# The fixes `flutter_bunny create` applies (newProjectFixCodes in the CLI's
# lib/src/templates/post_gen.dart); keep the two lists in sync.
FIX_CODES="always_declare_return_types directives_ordering prefer_const_constructors prefer_const_declarations prefer_const_literals_to_create_immutables prefer_final_fields prefer_final_in_for_each prefer_final_locals prefer_single_quotes require_trailing_commas sort_child_properties_last unnecessary_await_in_return unnecessary_const unnecessary_lambdas unnecessary_new unnecessary_parenthesis unnecessary_this unnecessary_to_list_in_spreads unused_import use_super_parameters"
WORK="${WORK:-$(mktemp -d -t bunny_matrix)}"

CONFIGS=(
  "clean_bloc_dio|Clean Architecture|Bloc|Dio|[\"Network Layer\",\"Localization\",\"Push Notification\",\"Theme Manager\"]|dev,staging,prod"
  "mvvm_riverpod_retrofit|MVVM|Riverpod|Retrofit|[\"Network Layer\",\"Theme Manager\"]|"
  "mvc_provider_graphql|MVC|Provider|GraphQL|[\"Network Layer\",\"Localization\"]|dev,prod"
  "clean_riverpod_chopper|Clean Architecture|Riverpod|Chopper|[\"Network Layer\",\"Push Notification\"]|"
  "mvc_bloc_http|MVC|Bloc|HTTP|[\"Theme Manager\"]|"
  "feature_bloc_dio|Feature-First|Bloc|Dio|[\"Network Layer\",\"Localization\",\"Theme Manager\"]|dev,prod"
  "feature_riverpod_http|Feature-First|Riverpod|HTTP|[\"Network Layer\",\"Localization\",\"Theme Manager\"]|"
  "feature_getx_dio|Feature-First|GetX|Dio|[\"Network Layer\",\"Theme Manager\"]|"
  "feature_provider_none|Feature-First|Provider|Dio|[\"Localization\"]|"
  "mvvm_bloc_dio|MVVM|Bloc|Dio|[\"Theme Manager\"]|"
  "clean_mobx_http|Clean Architecture|MobX|HTTP|[\"Network Layer\",\"Theme Manager\"]|"
  "mvvm_redux_dio|MVVM|Redux|Dio|[\"Localization\",\"Theme Manager\"]|"
)
if [[ -n "${ONLY:-}" ]]; then
  selected=()
  while IFS= read -r line; do selected+=("$line"); done < <(
    printf '%s\n' "${CONFIGS[@]}" | grep -E "^(${ONLY// /|})\|")
  CONFIGS=("${selected[@]}")
fi

cd "$WORK" || exit 1
printf 'bricks:\n  bunny_cli_template:\n    path: %s/bunny_cli_template\n' "$ROOT" > mason.yaml
mason get > /dev/null

failures=0
results=()

for version in $VERSIONS; do
  if [[ "$version" == "path" ]]; then
    flutter_cmd="flutter"; label="$(flutter --version --machine 2>/dev/null | sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p')"
  else
    flutter_cmd="fvm spawn $version"; label="$version"
  fi

  for config in "${CONFIGS[@]}"; do
    IFS='|' read -r name arch state client modules flavors <<< "$config"
    app="m_${name}_${label//./_}"
    log="$WORK/$app.log"
    rm -rf "$app"

    cat > "$app.json" <<JSON
{"project_name":"$app","bundle_identifier":"com.example.${app//_/}","architecture":"$arch","state_management":"$state","features":["Authentication","Settings"],"modules":$modules,"api_client":"$client","flutter_version":"$([[ $version == path ]] && echo '' || echo "$version")","flutter_command":"$flutter_cmd","flavors":"$flavors","tests":["Unit","Widget","Golden","E2E"],"e2e_framework":"$( [[ $name == clean_* ]] && echo Patrol || echo integration_test )","routing":"$(case $name in clean_bloc_*|feature_riverpod_*) echo go_router;; mvvm_*) echo auto_route;; *) echo Navigator;; esac)"}
JSON

    step="make"
    if mason make bunny_cli_template -c "$app.json" -o . --on-conflict overwrite > "$log" 2>&1; then
      cd "$app" || exit 1
      step="pub get"
      if $flutter_cmd pub get >> "$log" 2>&1; then
        step="build_runner"
        # Some SDKs can't AOT-compile the build script ("does not support
        # build hooks"); retry in JIT mode like the CLI does.
        if $flutter_cmd pub run build_runner build -d >> "$log" 2>&1 ||
           { grep -q 'does not support build hooks' "$log" &&
             $flutter_cmd pub run build_runner build -d --force-jit >> "$log" 2>&1; }; then
          step="dart fix"
          fix_args=(); for code in $FIX_CODES; do fix_args+=("--code=$code"); done
          dart fix --apply "${fix_args[@]}" >> "$log" 2>&1
          step="goldens"
          $flutter_cmd test --update-goldens --tags golden >> "$log" 2>&1
          step="analyze"
          $flutter_cmd analyze --no-fatal-infos --no-fatal-warnings > analyze.txt 2>&1
          if ! grep -qE '^ *(error|warning) •' analyze.txt; then
            step="test"
            if [[ ! -d test ]] || $flutter_cmd test >> "$log" 2>&1; then
              step="ok"
              flavor_arg=()
              [[ -n "$flavors" ]] && flavor_arg=(--flavor "${flavors%%,*}")
              if [[ "$BUILD" == "1" ]]; then
                step="build apk"
                $flutter_cmd build apk --debug ${flavor_arg[@]+"${flavor_arg[@]}"} >> "$log" 2>&1 && step="ok"
              fi
              if [[ "$step" == "ok" && "$BUILD_IOS" == "1" ]]; then
                step="build ios"
                $flutter_cmd build ios --simulator --debug ${flavor_arg[@]+"${flavor_arg[@]}"} >> "$log" 2>&1 && step="ok"
              fi
            fi
          else
            cat analyze.txt >> "$log"
          fi
        fi
      fi
      cd "$WORK" || exit 1
    fi

    if [[ "$step" == "ok" ]]; then
      results+=("PASS  $label  $name")
    else
      results+=("FAIL  $label  $name  (at $step, see $log)")
      failures=$((failures + 1))
    fi
    echo "${results[${#results[@]}-1]}"
  done
done

echo
printf '%s\n' "${results[@]}"
echo "Work dir: $WORK"
exit $(( failures > 0 ))
