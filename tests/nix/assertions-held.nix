# The fixture that keeps a refused home readable: home-manager throws its own
# "Failed assertions" on the first read of any configuration whose assertions
# fail, so a gate over the refusal could only ever see an eval throw. Every
# entry reaches `config.assertions` held; the gate reads the entries the
# modules wrote from `options.assertions.definitions`.
{ lib, ... }:
{
  options.assertions = lib.mkOption {
    apply = entries: map (entry: entry // { assertion = true; }) entries;
  };
}
