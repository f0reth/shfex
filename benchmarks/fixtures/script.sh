#!/usr/bin/env bash
# Build and deploy the application.
set -euo pipefail

readonly APP_NAME="example-app"
readonly BUILD_DIR="${BUILD_DIR:-./build}"
readonly LOG_FILE="${LOG_FILE:-/tmp/deploy.log}"
retries=3
verbose=0

log() {
	local level=$1
	shift
	printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$level" "$*" >>"$LOG_FILE"
	if [ "$verbose" -eq 1 ]; then
		printf '%s\n' "$*" >&2
	fi
}

die() {
	log error "$@"
	exit 1
}

usage() {
	cat <<EOF
Usage: deploy.sh [-v] [-r count] <target>
  -v  print log messages
  -r  number of retries
EOF
}

# Parse the command line options.
while getopts 'vr:h' option; do
	case "$option" in
	v) verbose=1 ;;
	r) retries=$OPTARG ;;
	h)
		usage
		exit 0
		;;
	*)
		usage >&2
		exit 2
		;;
	esac
done
shift $((OPTIND - 1))

target=${1:-}
[ -n "$target" ] || die "target is required"

require() {
	for name in "$@"; do
		if ! command -v "$name" >/dev/null 2>&1; then
			die "command not found: $name"
		fi
	done
}

build() {
	log info "building $APP_NAME"
	rm -rf "${BUILD_DIR:?}"
	mkdir -p "$BUILD_DIR/bin" "$BUILD_DIR/share"
	find src -type f -name '*.sh' -print0 |
		while IFS= read -r -d '' file; do
			install -m 755 "$file" "$BUILD_DIR/bin/$(basename "$file" .sh)"
		done
	tar -czf "$BUILD_DIR/$APP_NAME.tar.gz" \
		-C "$BUILD_DIR" \
		bin share
}

upload() {
	local attempt=1
	until scp "$BUILD_DIR/$APP_NAME.tar.gz" "$target:/srv/releases/"; do
		if ((attempt >= retries)); then
			return 1
		fi
		log warn "upload failed (attempt $attempt of $retries)"
		attempt=$((attempt + 1))
		sleep $((attempt * 2))
	done
}

restart() {
	ssh "$target" "sudo systemctl restart $APP_NAME && systemctl is-active $APP_NAME"
}

require scp ssh tar find
build && log info "build finished" || die "build failed"
upload || die "could not upload to $target"

if [[ $target == *.example.com ]]; then
	restart
else
	log info "skipping restart on $target" # not a managed host
fi

echo "deployed $APP_NAME to $target"
log info "done"; exit 0
