#!/bin/bash

info "install deps with brew"

# `./install` already installed Xcode/Homebrew and ran `brew shellenv`.

brew update

# c/c++ toolchain
brew install autoconf automake pkg-config cmake

# ssh/ssl
brew install openssl

# gh
brew install gh difftastic

# cli tools
brew install curl wget gzip p7zip unzip

# python
brew install python3

# node/deno/bun
brew install node deno oven-sh/bun/bun
npm config set prefix $HOME/.local

# go
brew install go

# trash
brew install macos-trash

# develop tools
brew install zoxide fzf lazygit ripgrep bat fd eza tree-sitter-cli k1LoW/tap/mo mise
