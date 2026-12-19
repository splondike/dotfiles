#!/bin/sh

# Arbitrary id
notification_id=10215

brightnessctl set "$1"

notify-send --expire-time 1000 --replace-id=$notification_id "Brightness $((100 * $(brightnessctl get) / $(brightnessctl max)))%"
