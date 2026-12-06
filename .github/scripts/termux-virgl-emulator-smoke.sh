#!/usr/bin/env bash
# Runs inside the real Termux app on an Android Emulator, via run-as.
set -Eeuo pipefail

export PREFIX="/data/data/com.termux/files/usr"
export TERMUX_PREFIX="$PREFIX"
export HOME="/data/data/com.termux/files/home"
export TMPDIR="$PREFIX/tmp"
export PATH="$PREFIX/bin:/system/bin:/system/xbin"
export TERMUX_APP_PACKAGE="com.termux"
export TERMUX_VERSION="0.118.3"
export TERMUX_APP__APP_VERSION_NAME="0.118.3"
mkdir -p "$HOME" "$PREFIX/tmp" "$PREFIX/bin"

echo "=== Termux runtime ==="
printf 'PREFIX=%s\n' "$PREFIX"
printf 'Android model: %s\n' "$(getprop ro.product.model)"
printf 'Android ABI: %s\n' "$(getprop ro.product.cpu.abi)"
printf 'EGL implementation: %s\n' "$(getprop ro.hardware.egl)"
uname -a

echo "=== Install Termux dependencies ==="
pkg update -y
pkg install -y proot-distro

echo "=== Install the repository GPU helper ==="
install -m 0755 "$HOME/udroid-gpu-host" "$PREFIX/bin/udroid-gpu-host"
udroid-gpu-host install

echo "=== Install Ubuntu PRoot guest ==="
proot-distro install ubuntu:24.04

echo "=== Start the real Android VirGL host ==="
udroid-gpu-host start
udroid-gpu-host status
test -S "$PREFIX/tmp/.virgl_test"

cat > "$HOME/virgl-egl-smoke.c" <<'C_SOURCE'
#include <EGL/egl.h>
#include <GLES2/gl2.h>
#include <stdio.h>
#include <string.h>

static int fail(const char *what, EGLDisplay display) {
    fprintf(stderr, "%s (EGL error 0x%04x)\n", what,
            display == EGL_NO_DISPLAY ? 0 : eglGetError());
    return 1;
}

int main(void) {
    EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    EGLint major = 0, minor = 0;
    EGLConfig config;
    EGLint count = 0;
    const EGLint config_attrs[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8,
        EGL_NONE
    };
    const EGLint context_attrs[] = {
        EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE
    };
    const EGLint surface_attrs[] = {
        EGL_WIDTH, 64, EGL_HEIGHT, 64, EGL_NONE
    };

    if (display == EGL_NO_DISPLAY)
        return fail("eglGetDisplay failed", display);
    if (!eglInitialize(display, &major, &minor))
        return fail("eglInitialize failed", display);
    if (!eglBindAPI(EGL_OPENGL_ES_API))
        return fail("eglBindAPI failed", display);
    if (!eglChooseConfig(display, config_attrs, &config, 1, &count) || count < 1)
        return fail("eglChooseConfig failed", display);

    EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT,
                                          context_attrs);
    if (context == EGL_NO_CONTEXT)
        return fail("eglCreateContext failed", display);

    EGLSurface surface = eglCreatePbufferSurface(display, config, surface_attrs);
    if (surface == EGL_NO_SURFACE)
        return fail("eglCreatePbufferSurface failed", display);
    if (!eglMakeCurrent(display, surface, surface, context))
        return fail("eglMakeCurrent failed", display);

    const char *renderer = (const char *)glGetString(GL_RENDERER);
    const char *version = (const char *)glGetString(GL_VERSION);
    if (!renderer || !version) {
        fprintf(stderr, "glGetString returned NULL\n");
        return 2;
    }
    printf("OpenGL ES renderer: %s\n", renderer);
    printf("OpenGL ES version: %s\n", version);

    if (!strstr(renderer, "virgl")) {
        fprintf(stderr, "Expected a VirGL renderer, got: %s\n", renderer);
        return 3;
    }
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroySurface(display, surface);
    eglDestroyContext(display, context);
    eglTerminate(display);
    return 0;
}
C_SOURCE

echo "=== Run a real Mesa virpipe client inside Ubuntu PRoot ==="
proot-distro login ubuntu --shared-home --shared-tmp -- bash -lc '
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y build-essential pkg-config libegl1-mesa-dev \
        libgles2-mesa-dev libgl1-mesa-dri

    cc /root/virgl-egl-smoke.c -o /root/virgl-egl-smoke \
        $(pkg-config --cflags --libs egl glesv2)

    EGL_PLATFORM=surfaceless \
    GALLIUM_DRIVER=virpipe \
    VTEST_SOCKET_NAME=/tmp/.virgl_test \
    LIBGL_ALWAYS_SOFTWARE=1 \
    LIBGL_DRI3_DISABLE=1 \
    MESA_NO_ERROR=1 \
    MESA_GL_VERSION_OVERRIDE=4.3COMPAT \
    MESA_GLES_VERSION_OVERRIDE=3.2 \
        /root/virgl-egl-smoke
'

echo "=== Confirm host socket and process ==="
udroid-gpu-host status
test -S "$PREFIX/tmp/.virgl_test"

echo "=== Stop the host cleanly ==="
udroid-gpu-host stop
test ! -S "$PREFIX/tmp/.virgl_test"
echo "TERMUX_VIRGL_EMULATOR_SMOKE=PASS"
