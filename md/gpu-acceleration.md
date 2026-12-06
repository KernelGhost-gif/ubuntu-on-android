# uDroid GPU acceleration for Termux + PRoot

This integration adds **VirGL OpenGL acceleration** to the classic Termux-based
uDroid installer. The Android host runs virgl_test_server_android; Ubuntu
uses Mesa's virpipe driver. The existing uDroid PRoot launcher binds Termux's
$PREFIX/tmp to the guest's /tmp, which is where the VirGL Unix socket is shared.

This is an OpenGL bridge using the Android vendor GLES driver. It is not
Turnip/KGSL Vulkan passthrough, and it does not make Vulkan applications inside
the guest hardware accelerated. On an Adreno device, the host EGL/GLES driver
is expected to use Qualcomm's Android graphics stack; verify the renderer in
the guest before treating it as working.

## 1. Install the uDroid integration

Use a local checkout of this fork so the installer can apply the matching
PRoot-launcher patch:

    git clone --branch feat/adreno-virgl-termux-integration https://github.com/KernelGhost-gif/ubuntu-on-android.git
    cd ubuntu-on-android
    bash install.sh

The installer copies udroid-gpu-host into Termux's $PREFIX/bin and applies
gpu/patches/fs-manager-udroid.patch to the fs-manager source before installing
it. If the launcher source changes upstream, the patch check fails rather than
silently installing a partially configured GPU path.

## 2. Install and start the Android host

In the Termux shell:

    udroid-gpu-host install
    udroid-gpu-host start

This enables x11-repo and installs virglrenderer-android. The server runs in
the background, creates the shared socket at
$PREFIX/tmp/.virgl_test, and writes its log to
$HOME/.local/state/udroid-gpu/virgl.log. The PRoot launcher already binds
$PREFIX/tmp to /tmp inside the guest; it passes
VTEST_SOCKET_NAME=/tmp/.virgl_test to Mesa's virpipe client.

## 3. Launch uDroid with VirGL

Once the host is running, normal uDroid logins automatically pass the VirGL
settings into the PRoot guest:

    udroid login jammy:xfce4

Or use the helper to start the host and launch the guest in one command:

    udroid-gpu-host run -- udroid login jammy:xfce4

Start the guest desktop as usual, for example with startvnc inside the Linux
guest. The same guest environment is used by applications started from that
session.

## 4. Verify actual rendering

Inside the Ubuntu guest, install the Mesa DRI modules and diagnostic tools,
then inspect the renderer:

    sudo apt update
    sudo apt install -y libgl1-mesa-dri mesa-utils
    glxinfo -B

Look for an OpenGL renderer containing virgl. The presence of the Termux-side
server or socket alone does not prove that guest rendering is accelerated. If the
renderer is llvmpipe, inspect the Termux log with udroid-gpu-host logs, then
check that the Android EGL/GLES host started successfully and that Termux's
VirGL log does not report an EGL or socket error.

## 5. Software fallback and controls

    # Force software rendering for this login:
    UDROID_GPU=software udroid login jammy:xfce4

    # Check the Android-side server:
    udroid-gpu-host status

    # Stop only the server managed by this helper:
    udroid-gpu-host stop

With the default UDROID_GPU=auto, uDroid selects VirGL only when it sees a
running virgl_test_server_android process. Otherwise it forces Mesa's llvmpipe
software renderer. UDROID_GPU=virgl can force the guest to try VirGL even when
Android restricts visibility of the host process.

## Device and driver limits

- No root access is required; the host runs as the Termux app.
- The host and guest must share the same Termux temporary directory. The
  fs-manager patch retains the existing shared-/tmp mount.
- VirGL exposes OpenGL, not Vulkan. This change does not claim native Turnip,
  direct KGSL access from glibc, or Vulkan passthrough.
- Actual acceleration depends on the device's Android EGL/GLES driver and
  Termux's VirGL build. Verify it on each device.
