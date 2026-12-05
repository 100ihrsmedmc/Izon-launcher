"""tools/izon_shader_probe.py: the classifications an on-device report relies on."""

import unittest

from tools import izon_shader_probe as probe


def pack(**files: str) -> dict[str, str]:
    return {name.replace("__", "/").replace("_DOT_", "."): text for name, text in files.items()}


class SkyTests(unittest.TestCase):
    def test_detects_geometry_hiding_and_black_skybasic(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh="void main(){ gl_Position = vec4(-1); }",
            gbuffers_skybasic_DOT_fsh="void main(){ gl_FragData[0] = vec4(0, 0, 0, 0); }",
        )
        stages = probe.report(files)["stages"]["gbuffers_skybasic"]
        self.assertTrue(stages["vsh"]["hides_geometry"])
        self.assertTrue(stages["fsh"]["writes_black"])

    def test_infinity_vertices_are_reported_separately(self):
        files = pack(
            shadow_DOT_vsh="void main(){ gl_Position = vec4(-1.0 / 0.0); }",
        )
        vsh = probe.report(files)["stages"]["shadow"]["vsh"]
        self.assertTrue(vsh["hides_geometry"])
        self.assertTrue(vsh["inf_vertices"])

    def test_a_sky_that_draws_is_not_mistaken_for_a_hiding_one(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh="void main(){ gl_Position = ftransform(); }",
            gbuffers_skybasic_DOT_fsh="void main(){ gl_FragData[0] = vec4(fogColor, 1.0); }",
        )
        stages = probe.report(files)["stages"]["gbuffers_skybasic"]
        self.assertFalse(stages["vsh"]["hides_geometry"])
        self.assertFalse(stages["fsh"]["writes_black"])

    def test_follows_an_include_and_the_dimension_mapping(self):
        files = pack(
            dimension_DOT_properties="dimension.world0=minecraft:overworld\n",
            **{
                "world0__gbuffers_skybasic_DOT_vsh": (
                    '#define DIMENSION_OVERWORLD\n#include "/program/gbuffers_skybasic.vsh"\n'
                ),
                "program__gbuffers_skybasic_DOT_vsh": (
                    "#if !(defined CUSTOM_SKYBOXES) || (defined DIMENSION_OVERWORLD)\n"
                    "gl_Position = vec4(-1);\n"
                    "#else\n"
                    "gl_Position = ftransform();\n"
                    "#endif\n"
                ),
            },
        )
        result = probe.report(files)
        self.assertEqual(result["overworld_folder"], "world0")
        self.assertTrue(result["stages"]["gbuffers_skybasic"]["vsh"]["hides_geometry"])

    def test_custom_skyboxes_makes_the_include_draw(self):
        files = pack(
            dimension_DOT_properties="dimension.world0=minecraft:overworld\n",
            shaders_DOT_properties="#define CUSTOM_SKYBOXES\n",
            **{
                "world0__gbuffers_skybasic_DOT_vsh": '#include "/program/gbuffers_skybasic.vsh"\n',
                "program__gbuffers_skybasic_DOT_vsh": (
                    "#if !(defined CUSTOM_SKYBOXES) || (defined DIMENSION_OVERWORLD)\n"
                    "gl_Position = vec4(-1);\n"
                    "#else\n"
                    "gl_Position = ftransform();\n"
                    "#endif\n"
                ),
            },
        )
        result = probe.report(files)
        self.assertFalse(result["stages"]["gbuffers_skybasic"]["vsh"]["hides_geometry"])


class DistanceHorizonsTests(unittest.TestCase):
    def test_a_guarded_use_is_not_reported(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh=(
                "uniform mat4 dhProjection;\n"
                "void main(){ vec4 p = vec4(0);\n"
                "#ifdef DISTANT_HORIZONS\n"
                "p = dhProjection * p;\n"
                "#endif\n"
                "gl_Position = p; }\n"
            ),
        )
        vsh = probe.report(files)["stages"]["gbuffers_skybasic"]["vsh"]
        self.assertEqual(vsh["dh_vx_unguarded"], [])
        self.assertIn("dhProjection", vsh["dh_vx_guarded"])

    def test_an_unguarded_use_is_reported(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh=(
                "uniform mat4 dhProjection;\n"
                "void main(){ gl_Position = dhProjection * vec4(0); }\n"
            ),
        )
        vsh = probe.report(files)["stages"]["gbuffers_skybasic"]["vsh"]
        self.assertEqual(vsh["dh_vx_unguarded"], ["dhProjection"])

    def test_the_present_branch_of_a_negated_guard_is_guarded(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh=(
                "uniform mat4 dhProjection;\n"
                "void main(){ vec4 p = vec4(0);\n"
                "#ifndef DISTANT_HORIZONS\n"
                "p = vec4(1);\n"
                "#else\n"
                "p = dhProjection * p;\n"
                "#endif\n"
                "gl_Position = p; }\n"
            ),
        )
        vsh = probe.report(files)["stages"]["gbuffers_skybasic"]["vsh"]
        self.assertEqual(vsh["dh_vx_unguarded"], [])
        self.assertIn("dhProjection", vsh["dh_vx_guarded"])

    def test_the_absent_branch_of_a_negated_guard_is_unguarded(self):
        files = pack(
            gbuffers_skybasic_DOT_vsh=(
                "uniform mat4 vxProj;\n"
                "void main(){ vec4 p = vec4(0);\n"
                "#if !defined(DISTANT_HORIZONS)\n"
                "p = vxProj * p;\n"
                "#endif\n"
                "gl_Position = p; }\n"
            ),
        )
        vsh = probe.report(files)["stages"]["gbuffers_skybasic"]["vsh"]
        self.assertEqual(vsh["dh_vx_unguarded"], ["vxProj"])


class PropertiesTests(unittest.TestCase):
    def test_switches_that_change_the_draw_path_are_kept(self):
        files = pack(
            shaders_DOT_properties=(
                "clouds=off\n"
                "alphaTest.gbuffers_clouds=GREATER 0.005\n"
                "colortex0ClearColor=0.1 0.2 0.3 1.0\n"
                "unrelated=value\n"
            ),
        )
        props = probe.report(files)["properties"]
        self.assertEqual(props["clouds"], "off")
        self.assertEqual(props["alphaTest.gbuffers_clouds"], "GREATER 0.005")
        self.assertEqual(props["colortex0ClearColor"], "0.1 0.2 0.3 1.0")
        self.assertNotIn("unrelated", props)


if __name__ == "__main__":
    unittest.main()
