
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

# Native Just keeps its display; HEI uses plain output.
display_mode := env_var_or_default('HOME_EDGE_INFRA_CLI', '') + env_var_or_default('NO_COLOR', '')
cyan := if display_mode == '' { '\033[1;36m' } else { '' }
blue := if display_mode == '' { '\033[1;34m' } else { '' }
green := if display_mode == '' { '\033[32m' } else { '' }
red := if display_mode == '' { '\033[31m' } else { '' }
reset := if display_mode == '' { '\033[0m' } else { '' }

separator := "────────────────────────────────────────"
runner := justfile_directory() / "scripts" / "run-stage.sh"

default:
    just --list
