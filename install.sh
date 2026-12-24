#!/bin/sh

APP_NAME="AppBox.app"
FILE_NAME="AppBox.app.zip"
APPLICATION_DIR="/Applications"
GITHUB_REPO="getappbox/AppBox-iOSAppsWirelessInstallation"
LATEST_URL="https://github.com/$GITHUB_REPO/releases/latest/download/$FILE_NAME"
TEAM_ID="3PQ7E4L589" # the Apple Developer team that signs AppBox

WORK_DIR=$(mktemp -d) || { echo "Error: Unable to create a temporary directory."; exit 1; }
PREVIOUS="$WORK_DIR/previous.app"
cleanup() {
    # Stopped halfway: put the previous version back
    if [ -e "$PREVIOUS" ] && [ ! -e "$APPLICATION_DIR/$APP_NAME" ]; then
        mv "$PREVIOUS" "$APPLICATION_DIR/$APP_NAME"
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Checking for latest version..."
VERSION=$(curl -fsS "https://api.github.com/repos/$GITHUB_REPO/releases/latest" 2>/dev/null \
    | grep '"tag_name"' \
    | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/')

if [ -n "$VERSION" ]; then
    FILE_URL="https://github.com/$GITHUB_REPO/releases/download/$VERSION/$FILE_NAME"
    echo "Latest version: $VERSION"
else
    FILE_URL="$LATEST_URL"
    echo "Could not reach the GitHub API (rate limited?) — downloading the latest release directly."
fi

# Check if AppBox is running and offer to quit
if pgrep -x "AppBox" > /dev/null 2>&1; then
    printf "AppBox is currently running. Quit AppBox to continue update? (y/n): "
    read -r answer < /dev/tty
    if [ "$answer" = "y" ] || [ "$answer" = "Y" ]; then
        echo "Quitting AppBox..."
        osascript -e 'quit app "AppBox"'
        sleep 2
        # Force kill if still running
        if pgrep -x "AppBox" > /dev/null 2>&1; then
            killall "AppBox" 2>/dev/null
            sleep 1
        fi
    else
        echo "Update cancelled."
        exit 0
    fi
fi

# Download
ARCHIVE="$WORK_DIR/$FILE_NAME"
echo "Downloading AppBox${VERSION:+ $VERSION}..."
if ! curl -fL --progress-bar -o "$ARCHIVE" "$FILE_URL"; then
    if [ "$FILE_URL" != "$LATEST_URL" ]; then
        echo "Download failed, retrying with the latest release URL..."
        if ! curl -fL --progress-bar -o "$ARCHIVE" "$LATEST_URL"; then
            echo "Error: Download failed."
            exit 1
        fi
    else
        echo "Error: Download failed."
        exit 1
    fi
fi

# Unpack somewhere safe first
STAGING="$WORK_DIR/staging"
mkdir -p "$STAGING"
if ! ditto -x -k "$ARCHIVE" "$STAGING" 2> /dev/null || [ ! -d "$STAGING/$APP_NAME" ]; then
    echo "Error: The downloaded file is not a valid AppBox archive."
    exit 1
fi

# macOS does not check apps that were fetched with curl when they are opened for the
# first time. So make sure here that this one is complete, unchanged and signed by AppBox.
if ! codesign --verify --deep --strict -R "=anchor apple generic and certificate leaf[subject.OU] = \"$TEAM_ID\"" "$STAGING/$APP_NAME" 2> /dev/null; then
    echo "Error: The signature of the downloaded app is not valid, so it was not installed."
    echo "Please report this at https://github.com/$GITHUB_REPO/issues"
    exit 1
fi

# AppBox 4 needs a newer macOS than AppBox 3 did. A version this Mac can't open must not
# take the place of one that works.
NEEDED_MACOS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$STAGING/$APP_NAME/Contents/Info.plist" 2> /dev/null)
THIS_MACOS=$(sw_vers -productVersion)
is_older() { # version, version
    awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, "."); for (i = 1; i <= 3; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 < y[i] + 0); exit 1 }'
}
if [ -n "$NEEDED_MACOS" ] && [ -n "$THIS_MACOS" ] && is_older "$THIS_MACOS" "$NEEDED_MACOS"; then
    echo "Error: AppBox${VERSION:+ $VERSION} needs macOS $NEEDED_MACOS or later, and this Mac has $THIS_MACOS. Nothing was changed."
    echo "Older versions are at https://github.com/$GITHUB_REPO/releases"
    exit 1
fi

# The previous version stays until the new one is in place, so nothing that goes
# wrong here can leave the machine without AppBox.
echo "Installing AppBox${VERSION:+ $VERSION}..."
if [ -e "$APPLICATION_DIR/$APP_NAME" ] && ! mv "$APPLICATION_DIR/$APP_NAME" "$PREVIOUS"; then
    echo "Error: Unable to replace AppBox in $APPLICATION_DIR."
    echo "Allow it for your terminal in System Settings > Privacy & Security > App Management, or move the old AppBox to the Trash. Then try again."
    exit 1
fi
if ! mv "$STAGING/$APP_NAME" "$APPLICATION_DIR/$APP_NAME"; then
    rm -rf "${APPLICATION_DIR:?}/$APP_NAME" # what there is of it; the previous version returns on exit
    echo "Error: Unable to move AppBox into $APPLICATION_DIR."
    exit 1
fi

# Launch
echo "Starting AppBox..."
open "$APPLICATION_DIR/$APP_NAME"
echo "AppBox${VERSION:+ $VERSION} installed successfully!"
