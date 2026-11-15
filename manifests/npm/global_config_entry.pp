# See README.md for usage information.
define nodejs::npm::global_config_entry (
  Enum['present', 'absent'] $ensure = 'present',
  String[1] $config_setting = $title,
  Optional[Variant[Boolean, Numeric, String[1]]] $value = undef,
  Optional[Stdlib::Absolutepath] $config_path = undef,
  Boolean $show_diff = false,
) {
  if $facts['os']['family'] == 'windows' {
    fail("${module_name}::npm::global_config_entry is not supported on Windows")
  }

  include nodejs

  if $ensure == 'present' and $value == undef {
    fail("${module_name}::npm::global_config_entry[${title}]: 'value' is required when 'ensure' is set to 'present'")
  }

  if $ensure == 'absent' and $value != undef {
    fail("${module_name}::npm::global_config_entry[${title}]: 'value' must not be set when 'ensure' is set to 'absent'")
  }

  # npm keeps its global configuration in `<prefix>/etc/npmrc`, where <prefix>
  # is the parent of the directory that holds the npm binary. Some distribution
  # packages (Debian, Ubuntu, Amazon Linux 2023 and the Red Hat family from
  # version 9) ship a builtin npmrc that moves the file to /etc/npmrc, while
  # the Nodesource packages and older distributions keep npm's default, so the
  # derived path depends on where npm comes from. The fact is authoritative,
  # but only for the `npm` found in PATH, and it is not available when npm is
  # installed by the very catalog that sets the entry.
  $npm_binary = regsubst($nodejs::npm_path, '^"(.*)"$', '\1')
  $prefix_config_path = "${dirname(dirname($npm_binary))}/etc/npmrc"
  $default_npm_path = $nodejs::npm_path == $nodejs::params::npm_path
  $distribution_npm = $default_npm_path and !($nodejs::manage_package_repo and $nodejs::repo_class == 'nodejs::repo::nodesource')
  $distribution_config_path = $facts['os']['family'] ? {
    'Debian' => '/etc/npmrc',
    'RedHat' => ($facts['os']['name'] == 'Amazon' or versioncmp($facts['os']['release']['major'], '9') >= 0) ? {
      true    => '/etc/npmrc',
      default => $prefix_config_path,
    },
    default  => $prefix_config_path,
  }
  $derived_config_path = $distribution_npm ? {
    true    => $distribution_config_path,
    default => $prefix_config_path,
  }

  # A custom npm_path may point at another installation with its own global
  # config, so the fact, which speaks for the npm in PATH, is ignored then.
  $fact_config_path = $default_npm_path ? {
    true    => $facts['npm_globalconfig_path'],
    default => undef,
  }

  if $config_path == undef and $fact_config_path != undef and $fact_config_path != $derived_config_path {
    warning("${module_name}::npm::global_config_entry[${title}]: npm reports '${fact_config_path}' but '${derived_config_path}' was derived, using '${fact_config_path}' and leaving any value in the derived file behind; set config_path to pin the file")
  }

  $resolved_config_path = pick($config_path, $fact_config_path, $derived_config_path)

  # A relative npm_path, such as a bare 'npm', would derive a relative path
  # from the working directory of the agent.
  if $resolved_config_path !~ /^\// {
    fail("${module_name}::npm::global_config_entry[${title}]: '${resolved_config_path}' is not an absolute path, set config_path")
  }

  $config_dir = dirname($resolved_config_path)

  if $resolved_config_path == "${facts['root_home']}/.npmrc" {
    fail("${module_name}::npm::global_config_entry[${title}]: ${resolved_config_path} is managed by nodejs::install (npmrc_config), use nodejs::npmrc_config instead")
  }

  if $ensure == 'present' {
    # ini_setting writes the value verbatim, while npm's ini parser ends a
    # value at an unescaped '#' or ';' and uses '\' as the escape character.
    # Escape them the way npm does, so npm reads back the declared value.
    if $value =~ String {
      $ini_value = regsubst($value, '([\\\\#;])', '\\\\\1', 'G')
    } else {
      $ini_value = $value
    }

    # ini_setting cannot create a missing parent directory, and on a fresh
    # node `<prefix>/etc` does not exist yet (e.g. /usr/etc for the Nodesource
    # packages). Create it only when missing: an existing directory such as
    # /etc or /root is never touched, so its owner and mode stay as they are.
    # Several entries share one directory, so declare the exec idempotently.
    ensure_resource('exec', "nodejs npm global_config_entry mkdir ${config_dir}", {
      'command' => ['mkdir', '-p', $config_dir],
      'creates' => $config_dir,
      'path'    => ['/bin', '/usr/bin'],
      'require' => Class['nodejs'],
    })

    $ini_require = [Class['nodejs'], Exec["nodejs npm global_config_entry mkdir ${config_dir}"]]
  } else {
    $ini_value = undef
    $ini_require = [Class['nodejs']]
  }

  ini_setting { "nodejs npm global_config_entry ${title}":
    ensure    => $ensure,
    path      => $resolved_config_path,
    setting   => $config_setting,
    value     => $ini_value,
    show_diff => $show_diff,
    require   => $ini_require,
  }
}
