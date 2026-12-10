#!/usr/bin/env bash

set -euo pipefail

PACKAGE_MANAGER=""
SUDO=""
DRY_RUN=0
SKIP_HEADLESS=0

usage() {
	cat <<'EOF'
Usage: install_nvim_deps.sh [options]

Installs the external dependencies used by this Neovim config.

Options:
	--dry-run       Print commands without executing them
	--skip-headless Skip Plug/Treesitter/Mason bootstrap in headless Neovim
	-h, --help      Show this help message
EOF
}

log() {
	printf '[install] %s\n' "$*"
}

warn() {
	printf '[warn] %s\n' "$*" >&2
}

run() {
	if [[ "$DRY_RUN" -eq 1 ]]; then
		printf '[dry-run] %s\n' "$*"
		return 0
	fi

	"$@"
}

have() {
	command -v "$1" >/dev/null 2>&1
}

need_sudo() {
	if [[ "${EUID}" -ne 0 ]] && have sudo; then
		SUDO="sudo"
	fi
}

detect_package_manager() {
	if have apt-get; then
		PACKAGE_MANAGER="apt"
	elif have dnf; then
		PACKAGE_MANAGER="dnf"
	elif have pacman; then
		PACKAGE_MANAGER="pacman"
	elif have zypper; then
		PACKAGE_MANAGER="zypper"
	elif have brew; then
		PACKAGE_MANAGER="brew"
	else
		warn "No supported package manager found. Install dependencies manually."
		exit 1
	fi
}

install_required_packages() {
	local -a packages=("$@")

	case "$PACKAGE_MANAGER" in
		apt)
			run ${SUDO:+$SUDO} apt-get update
			run ${SUDO:+$SUDO} env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"
			;;
		dnf)
			run ${SUDO:+$SUDO} dnf install -y "${packages[@]}"
			;;
		pacman)
			run ${SUDO:+$SUDO} pacman -Sy --needed --noconfirm "${packages[@]}"
			;;
		zypper)
			run ${SUDO:+$SUDO} zypper --non-interactive install --no-recommends "${packages[@]}"
			;;
		brew)
			run brew install "${packages[@]}"
			;;
		*)
			warn "Unsupported package manager: $PACKAGE_MANAGER"
			exit 1
			;;
	esac
}

install_optional_packages() {
	local package

	for package in "$@"; do
		case "$PACKAGE_MANAGER" in
			apt)
				run ${SUDO:+$SUDO} env DEBIAN_FRONTEND=noninteractive apt-get install -y "$package" || warn "Skipping optional package: $package"
				;;
			dnf)
				run ${SUDO:+$SUDO} dnf install -y "$package" || warn "Skipping optional package: $package"
				;;
			pacman)
				run ${SUDO:+$SUDO} pacman -Sy --needed --noconfirm "$package" || warn "Skipping optional package: $package"
				;;
			zypper)
				run ${SUDO:+$SUDO} zypper --non-interactive install --no-recommends "$package" || warn "Skipping optional package: $package"
				;;
			brew)
				run brew install "$package" || warn "Skipping optional package: $package"
				;;
		esac
	done
}

ensure_local_bin() {
	run mkdir -p "$HOME/.local/bin"
	case ":$PATH:" in
		*":$HOME/.local/bin:"*) ;;
		*)
			warn "$HOME/.local/bin is not on PATH. Add it if the helper symlinks below are not found."
			;;
	esac
}

create_helper_symlink() {
	local source_bin="$1"
	local target_bin="$2"

	if have "$target_bin" || ! have "$source_bin"; then
		return 0
	fi

	ensure_local_bin
	run ln -sf "$(command -v "$source_bin")" "$HOME/.local/bin/$target_bin"
	log "Created helper symlink: $target_bin -> $source_bin"
}

install_system_packages() {
	case "$PACKAGE_MANAGER" in
		apt)
			install_required_packages \
				git curl unzip tar gzip xz-utils build-essential pkg-config cmake \
				ripgrep fd-find fzf bat jq tmux shellcheck lua5.4 luarocks \
				python3 python3-pip python3-venv nodejs npm clang-format cppcheck \
				golang cargo neovim
			install_optional_packages xclip wl-clipboard toolbox
			;;
		dnf)
			install_required_packages \
				git curl unzip tar gzip xz gcc gcc-c++ make pkgconf-pkg-config cmake \
				ripgrep fd-find fzf bat jq tmux ShellCheck lua luarocks \
				python3 python3-pip nodejs npm clang-tools-extra cppcheck go cargo neovim
			install_optional_packages xclip wl-clipboard toolbox
			;;
		pacman)
			install_required_packages \
				git curl unzip tar gzip xz base-devel pkgconf cmake ripgrep fd fzf \
				bat jq tmux shellcheck lua luarocks python python-pip nodejs npm \
				clang cppcheck go rust neovim
			install_optional_packages xclip wl-clipboard toolbox
			;;
		zypper)
			install_required_packages \
				git curl unzip tar gzip xz gcc gcc-c++ make pkg-config cmake \
				ripgrep fd fzf bat jq tmux ShellCheck lua54 luarocks python3 \
				python3-pip nodejs npm clang-tools cppcheck go rust neovim
			install_optional_packages xclip wl-clipboard toolbox
			;;
		brew)
			install_required_packages \
				git curl unzip xz cmake pkg-config ripgrep fd fzf bat jq tmux \
				shellcheck lua luarocks python node clang-format cppcheck go rust neovim
			install_optional_packages toolbox
			;;
	esac

	create_helper_symlink fdfind fd
	create_helper_symlink batcat bat
	create_helper_symlink luac5.4 luac
	create_helper_symlink luac5.3 luac
	create_helper_symlink luac5.2 luac
	create_helper_symlink luac5.1 luac
}

install_python_tools() {
	if ! have python3; then
		warn "python3 is not installed; skipping Python tooling"
		return 0
	fi

	run python3 -m pip install --user --upgrade pip
	run python3 -m pip install --user black isort pylint
}

npm_global_install() {
	local -a packages=("$@")
	local -a install_cmd=(npm install -g "${packages[@]}")

	if [[ "$DRY_RUN" -eq 1 ]]; then
		run "${install_cmd[@]}"
		return 0
	fi

	if "${install_cmd[@]}"; then
		return 0
	fi

	if [[ -n "$SUDO" ]]; then
		run "$SUDO" "${install_cmd[@]}"
	else
		warn "npm global install failed and sudo is unavailable. Install these manually: ${packages[*]}"
	fi
}

install_node_tools() {
	if ! have npm; then
		warn "npm is not installed; skipping Node tooling"
		return 0
	fi

	npm_global_install stylelint htmlhint prettier prettierd
}

install_rust_components() {
	if have rustup; then
		run rustup component add clippy rustfmt
	elif have cargo; then
		warn "cargo is installed but rustup is not. Install rustup if you want clippy and rustfmt managed automatically."
	fi

	if have cargo && ! have stylua; then
		run cargo install stylua || warn "Failed to install stylua with cargo"
	fi
}

bootstrap_neovim() {
	if [[ "$SKIP_HEADLESS" -eq 1 ]]; then
		log "Skipping headless Neovim bootstrap"
		return 0
	fi

	if ! have nvim; then
		warn "nvim is not installed; skipping headless bootstrap"
		return 0
	fi

	log "Installing Neovim plugins with Plug"
	run nvim --headless "+PlugInstall --sync" +qa

	log "Updating Treesitter parsers"
	run nvim --headless "+TSUpdateSync" +qa || warn "Treesitter update failed"

	log "Installing Mason packages used by the config"
	run nvim --headless "+MasonInstall lua-language-server pyright typescript-language-server" +qa || warn "Mason install failed"
}

main() {
	while [[ $# -gt 0 ]]; do
		case "$1" in
			--dry-run)
				DRY_RUN=1
				;;
			--skip-headless)
				SKIP_HEADLESS=1
				;;
			-h|--help)
				usage
				exit 0
				;;
			*)
				warn "Unknown option: $1"
				usage
				exit 1
				;;
		esac
		shift
	done

	need_sudo
	detect_package_manager

	log "Using package manager: $PACKAGE_MANAGER"
	install_system_packages
	install_python_tools
	install_node_tools
	install_rust_components
	bootstrap_neovim

	log "Done"
}

main "$@"