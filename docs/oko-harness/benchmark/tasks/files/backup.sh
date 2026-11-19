#!/bin/sh
# Copies the weekly report into the archive folder.
SOURCE="weekly-report.txt"
DESTINATION="archive"

mkdir -p "$DESTINATION"
cp "$SOURCE" "$DESTINATON/"
echo "Backed up $SOURCE"
