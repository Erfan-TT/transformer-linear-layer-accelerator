# Render the P&R GDS to a PNG without a display (KLayout batch mode).
#
#   klayout -zz -r util/render_gds.py \
#     -rd gds=implementation/innovus/artefacts/export/basil_linear_accel.gds \
#     -rd lyp=$IHP_PDK_ROOT/libs.tech/klayout/tech/sg13g2.lyp \
#     -rd out=figures/layout.png
#
# Optional:
#   -rd layers=8,10,30,50,67,126,134   GDS layer numbers to show (datatype 0 only)
#   -rd width=2400                     image width in pixels (height follows the die)
#   -rd bg=white|black                 background colour
#   -rd solid=1                        solid fills instead of the PDK stipples
#
# Layer numbers (IHP SG13G2): Activ 1, GatPoly 5, Cont 6, Metal1 8, Metal2 10,
# Metal3 30, Metal4 50, Metal5 67, TopMetal1 126, TopMetal2 134,
# prBoundary 189. Vias: 19, 29, 49, 66, 125, 133.

def opt(name, default):
    return globals().get(name, default)

gds_path = opt("gds", None)
lyp_path = opt("lyp", None)
out_path = opt("out", "layout.png")
width    = int(opt("width", "2400"))
bg       = opt("bg", "white")
solid    = opt("solid", "0") == "1"
# Default: the routing metals plus the die boundary. No FEOL (too dense to
# read at chip scale), no vias, no pin/text/fill purposes.
shown    = {int(x) for x in opt("layers", "8,10,30,50,67,126,134,189").split(",")}

if not gds_path or not lyp_path:
    raise RuntimeError("pass -rd gds=... and -rd lyp=...")

view = pya.LayoutView()
view.set_config("background-color", "#ffffff" if bg == "white" else "#000000")
view.set_config("grid-visible", "false")
view.set_config("grid-show-ruler", "true")     # keep the scale bar
view.set_config("text-visible", "false")       # net / instance / pin labels
view.set_config("cell-box-visible", "false")
view.set_config("bitmap-oversampling", "2")

view.load_layout(gds_path, True)
view.load_layer_props(lyp_path)
view.max_hier()

it = view.begin_layers()
while not it.at_end():
    lp = it.current()
    if not lp.has_children():
        keep = lp.source_layer in shown and lp.source_datatype == 0
        lp.visible = keep
        if keep and solid:
            lp.dither_pattern = 0                # solid
    it.next()

# Frame the die with a small margin and give the image the die's aspect ratio.
cell = view.active_cellview().cell
box = cell.dbbox()
margin = 0.03 * max(box.width(), box.height())
box = box.enlarged(pya.DVector(margin, margin))
height = max(1, int(round(width * box.height() / box.width())))
view.zoom_box(box)

view.save_image_with_options(out_path, width, height, 0, 2, 0, box, False)
print(f"wrote {out_path} ({width}x{height}), layers {sorted(shown)}")
