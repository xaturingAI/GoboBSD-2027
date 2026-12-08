#!/bin/sh
set -eu

cd "$(dirname "$(realpath "$0")")"
. ./create_env.inc

if [ ! -d "${BOOTDIR:?}" ]; then
	mkdir "${BOOTDIR:?}"
	tar -cf - -C "${DESTDIR:?}" boot | tar -xpf - -C "${BOOTDIR:?}"
fi
