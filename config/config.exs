# SPDX-FileCopyrightText: 2025 James Harton
#
# SPDX-License-Identifier: Apache-2.0

import Config

config :git_ops,
  mix_project: Mix.Project.get!(),
  changelog_file: "CHANGELOG.md",
  repository_url: "https://github.com/beam-bots/bb_kino",
  manage_mix_version?: true,
  manage_readme_version: "README.md",
  version_tag_prefix: "v"

# Membrane logs every pipeline step at debug, which buries test output.
if config_env() == :test do
  config :logger, level: :warning
end
