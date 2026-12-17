#!/bin/sh

actions="blank\npoweroff\nreboot\ntoggle-theme"
rtn=$(echo -e $actions | rofi -i -dmenu)

case $rtn in
blank)
    sleep 1
    kill -s USR1 `pgrep swayidle`
    ;;
poweroff)
    systemctl poweroff
    ;;
reboot)
    systemctl reboot
    ;;
toggle-theme)
    if [ "$(dconf read /org/gnome/desktop/interface/color-scheme)" = "'prefer-dark'" ];then
        dconf write /org/gnome/desktop/interface/color-scheme "'prefer-light'"
    else
        dconf write /org/gnome/desktop/interface/color-scheme "'prefer-dark'"
    fi
    ;;
esac
