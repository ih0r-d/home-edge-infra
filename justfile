
set quiet
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

import 'just/setup.just'
import 'just/validation.just'
import 'just/infrastructure.just'
import 'just/network.just'
import 'just/storage.just'
import 'just/administration.just'
import 'just/backup.just'
import 'just/services.just'
import 'just/mqtt.just'
import 'just/homeassistant.just'
import 'just/zigbee2mqtt.just'
import 'just/go2rtc.just'
import 'just/deployment.just'

ansible_dir := justfile_directory() / "ansible"
services_dir := justfile_directory() / "services"

# Terminal colors
cyan := '\033[1;36m'
blue := '\033[1;34m'
green := '\033[32m'
red := '\033[31m'
reset := '\033[0m'

separator := "────────────────────────────────────────"

default:
    just --list
