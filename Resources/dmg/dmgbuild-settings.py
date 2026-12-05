import os

app = os.environ["GPRO_DMG_APP"]
background = os.environ["GPRO_DMG_BACKGROUND"]

files = [app]
symlinks = {"Applications": "/Applications"}

format = "UDZO"
filesystem = "HFS+"

icon_locations = {
    "GPro Copilot.app": (175, 195),
    "Applications": (465, 195),
}

window_rect = ((200, 200), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
background = background
arrange_by = None
label_pos = "bottom"
text_size = 13
icon_size = 100
