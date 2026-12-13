bl_info = {
    "name": "GooseForge — Pure-Goose Own-AI 3D & 2D Asset Bridge",
    "author": "GooseForge",
    "version": (0, 1, 0),
    "blender": (3, 6, 0),
    "location": "View3D > Sidebar (N) > GooseForge",
    "description": "Generate 3D/2D assets locally using the ultra-light GooseForge native binary and import GLB or editable parts straight into Blender.",
    "category": "Add Mesh",
}

import os
import subprocess
import tempfile
import bpy
from bpy.props import StringProperty, EnumProperty, BoolProperty


class GOOSEFORGE_OT_Generate(bpy.types.Operator):
    bl_idname = "gooseforge.generate_3d"
    bl_label = "Generate & Import 3D Asset"
    bl_options = {"REGISTER", "UNDO"}

    def execute(self, context):
        props = context.scene.gooseforge_props
        exe = bpy.path.abspath(props.binary_path)
        if not os.path.isfile(exe):
            self.report({"ERROR"}, f"GooseForge binary not found: {exe}")
            return {"CANCELLED"}

        out_root = tempfile.mkdtemp(prefix="gooseforge_blender_")
        name = props.asset_name.strip() or "gf_asset"

        cmd = [
            exe,
            "gen3d",
            props.prompt,
            "--name", name,
            "--engine", "blender",
            "--out", out_root,
        ]
        if props.preset != "auto":
            cmd.extend(["--preset", props.preset])
        if not props.with_lods:
            cmd.append("--no-lods")

        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            self.report({"ERROR"}, f"GooseForge failed: {res.stderr or res.stdout}")
            return {"CANCELLED"}

        asset_dir = os.path.join(out_root, "3d", name)
        if props.import_editable_py:
            py_path = os.path.join(asset_dir, f"{name}_blender.py")
            if os.path.isfile(py_path):
                with open(py_path, "r", encoding="utf-8") as f:
                    exec(compile(f.read(), py_path, "exec"), {"__name__": "__main__"})
                self.report({"INFO"}, f"Imported editable parts from {py_path}")
                return {"FINISHED"}

        glb_path = os.path.join(asset_dir, f"{name}.glb")
        if os.path.isfile(glb_path):
            bpy.ops.import_scene.gltf(filepath=glb_path)
            self.report({"INFO"}, f"Imported {glb_path}")
            return {"FINISHED"}

        self.report({"ERROR"}, f"No GLB output found in {asset_dir}")
        return {"CANCELLED"}


class GooseForgeProps(bpy.types.PropertyGroup):
    binary_path: StringProperty(
        name="Binary",
        description="Path to compiled gooseforge executable",
        subtype="FILE_PATH",
        default="/home/antigravity/gooseforge/gooseforge",
    )
    asset_name: StringProperty(name="Name", default="magic_sword")
    prompt: StringProperty(
        name="Prompt (ID/EN)",
        description="Describe the 3D asset in Indonesian or English",
        default="pedang kristal api low poly",
    )
    preset: EnumProperty(
        name="Preset",
        items=[
            ("auto", "Auto (Own AI)", "Let GooseForge AI decide"),
            ("low_poly", "Low-Poly 3D", "Stylized low-poly game asset"),
            ("weapon_3d", "Weapon 3D", "Sword / Axe / Shield"),
            ("building_3d", "Building 3D", "Tower / Cottage"),
            ("isometric_3d", "Isometric UI 3D", "Abstract isometric UI object"),
            ("character_3d", "Character 3D", "Stylized A-pose character"),
        ],
        default="auto",
    )
    with_lods: BoolProperty(name="Generate LOD1/LOD2", default=True)
    import_editable_py: BoolProperty(
        name="Import Editable Primitives (.py)",
        description="Run generated Blender Python script instead of single merged GLB",
        default=False,
    )


class GOOSEFORGE_PT_Panel(bpy.types.Panel):
    bl_label = "GooseForge AI Studio"
    bl_idname = "GOOSEFORGE_PT_panel"
    bl_space_type = "VIEW_3D"
    bl_region_type = "UI"
    bl_category = "GooseForge"

    def draw(self, context):
        layout = self.layout
        props = context.scene.gooseforge_props
        layout.prop(props, "binary_path")
        layout.prop(props, "asset_name")
        layout.prop(props, "prompt")
        layout.prop(props, "preset")
        layout.prop(props, "with_lods")
        layout.prop(props, "import_editable_py")
        layout.operator("gooseforge.generate_3d", icon="MESH_ICOSPHERE")


classes = (GooseForgeProps, GOOSEFORGE_OT_Generate, GOOSEFORGE_PT_Panel)


def register():
    for c in classes:
        bpy.utils.register_class(c)
    bpy.types.Scene.gooseforge_props = bpy.props.PointerProperty(type=GooseForgeProps)


def unregister():
    del bpy.types.Scene.gooseforge_props
    for c in reversed(classes):
        bpy.utils.unregister_class(c)


if __name__ == "__main__":
    register()
