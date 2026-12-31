#!/bin/sh
# The packages MacVic's Linux app builds against (Ubuntu 26.04 and Debian),
# and those it uses at run time: GStreamer's encoders, for recordings.
# Swift comes from swift.org (swiftly), and Rust from rustup.rs.
set -e
sudo apt-get install -y \
    libgtk-4-dev libadwaita-1-dev libepoxy-dev libsdl3-dev \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libcairo2-dev zlib1g-dev \
    gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-libav
