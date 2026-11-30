#!/bin/bash

setup_server_base
setup_install_bundle "server" || return 1

setup_finalize_type
