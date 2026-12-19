# nix-shell --impure /etc/nixos/modules/ai/cuda-shell.nix
let
  flake = builtins.getFlake "path:/etc/nixos";
  pkgs = import flake.inputs.nixpkgs { system = builtins.currentSystem; config.allowUnfree = true; };
  cuda = pkgs.cudaPackages_12_8;
in (pkgs.mkShell.override { stdenv = cuda.backendStdenv; }) {
  nativeBuildInputs = [ pkgs.cmake pkgs.ninja pkgs.git pkgs.pkg-config cuda.cuda_nvcc ];
  buildInputs = [ cuda.cuda_cudart cuda.libcublas cuda.cuda_cccl cuda.cuda_nvml_dev ];
  shellHook = ''
    # NVCC also preprocesses CUDA sources outside the host compiler wrapper.
    export NVCC_PREPEND_FLAGS="-I${cuda.cuda_nvml_dev.include}/include ''${NVCC_PREPEND_FLAGS:-}"
    test -r "${cuda.cuda_nvml_dev.include}/include/nvml.h" || { echo "Missing nvml.h" >&2; exit 1; }
    export LD_LIBRARY_PATH=/run/opengl-driver/lib
  '';
}
