
set quiet
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

import 'just/setup.just'
import 'just/validation.just'
import 'just/infrastructure.just'
import 'just/network.just'
import 'just/storage.just'
import 'just/administration.just'
import 'just/backup.just'
import 'just/deployment.just'
import 'just/release.just'

ansible_dir := justfile_directory() / "ansible"

project_name := shell("source \"$1/scripts/project.sh\"; printf '%s' \"$PROJECT_NAME\"", justfile_directory())
project_banner := uppercase(project_name)

# Terminal colors
cyan := '\033[1;36m'
blue := '\033[1;34m'
green := '\033[32m'
red := '\033[31m'
reset := '\033[0m'

separator := "────────────────────────────────────────"
runner := justfile_directory() / "scripts" / "run-stage.sh"

default:
    just --list
