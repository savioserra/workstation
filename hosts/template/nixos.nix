# The native NixOS template's boot and root-filesystem fixture. A captured
# machine supplies its own hardware and boot declarations outside this tree.
{ ... }:
{
  fileSystems."/" = {
    device = "/dev/sda";
    fsType = "ext4";
  };
  boot.loader.grub.devices = [ "/dev/sda" ];
}
