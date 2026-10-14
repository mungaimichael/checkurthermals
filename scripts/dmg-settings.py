# dmgbuild settings for the CheckUrThermals disk image. Run through
# scripts/make-dmg.sh, which passes the paths below with -D.
#
# The window is 600 x 400 points. Icon positions are the centre of each icon,
# measured from the window's top-left, and must line up with the arrow drawn in
# Resources/dmg/background.png (see scripts/dmg-background.py).
import os.path

# dmgbuild runs this file with `defines` holding the -D values.
application = defines.get("app", "build/CheckUrThermals.app")  # noqa: F821
app_name = os.path.basename(application)

format = "UDZO"  # zlib-compressed, opens on every supported macOS version
filesystem = "HFS+"

files = [application]
symlinks = {"Applications": "/Applications"}
hide_extensions = [app_name]  # "CheckUrThermals", not "CheckUrThermals.app"

# Volume icon (Finder sidebar and desktop). background@2x.png is picked up
# automatically next to background.png for Retina screens.
icon = defines.get("icon")  # noqa: F821
background = defines.get("background")  # noqa: F821

window_rect = ((200, 120), (600, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 128
text_size = 13
icon_locations = {
    app_name: (160, 190),
    "Applications": (440, 190),
}
