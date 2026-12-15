{ pkgs, ... }:
{
  # LM Studio: GUI + local server (:1234). Engine runtimes (llama.cpp ROCm / Vulkan / CPU)
  # are downloaded in-app and run inside the package's FHS env.
  environment.systemPackages = [ pkgs.unstable.lmstudio ];
}
