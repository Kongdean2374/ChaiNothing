import importlib.util, pathlib, unittest, struct, zlib, tempfile
root=pathlib.Path(__file__).resolve().parent
def load(name):
    spec=importlib.util.spec_from_file_location(name,root/(name+".py"))
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
info=load("validate-app-info")
upload=load("upload-testflight")
class ReleaseMetadata(unittest.TestCase):
    def test_orientations(self):
        valid={"CFBundleIdentifier":"cc.chaihome.nothing","UIDeviceFamily":[1,2],"UISupportedInterfaceOrientations":list(info.PAD),"UISupportedInterfaceOrientations~iphone":list(info.PHONE),"UISupportedInterfaceOrientations~ipad":list(info.PAD),"SKIncludeConsumableInAppPurchaseHistory":True}
        info.validate(valid)
        for override in [{"UISupportedInterfaceOrientations~ipad":[]},{"UISupportedInterfaceOrientations":[]},{"UIDeviceFamily":[1]},{"UIRequiresFullScreen":True},{"SKIncludeConsumableInAppPurchaseHistory":False}]:
            with self.assertRaises(ValueError): info.validate(valid|override)
    def test_upload(self):
        self.assertTrue(upload.accepted(0,"UPLOAD SUCCEEDED with no errors"))
        self.assertFalse(upload.accepted(0,"UPLOAD FAILED with 1 error\nValidation failed (409)"))
        self.assertFalse(upload.accepted(0,"UPLOAD SUCCEEDED\nERROR: rejected"))
        self.assertFalse(upload.accepted(1,"UPLOAD SUCCEEDED"))
        self.assertFalse(upload.accepted(0,""))
    def test_icon_is_opaque_pure_black(self):
        icon = load("generate-app-icon").png_bytes()
        self.assertEqual(icon[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">IIBBBBB", icon[16:29]), (1024,1024,8,2,0,0,0))
        pos = 8
        payload = b""
        while pos < len(icon):
            n = struct.unpack(">I", icon[pos:pos+4])[0]
            tag = icon[pos+4:pos+8]
            if tag == b"IDAT": payload += icon[pos+8:pos+8+n]
            pos += n + 12
        self.assertEqual(zlib.decompress(payload), bytes(1024*(1+3*1024)))
    def test_native_languages_required(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = pathlib.Path(tmp)
            with self.assertRaises(ValueError): info.validate_bundle(app)
            for lang in ("zh-Hant", "en"):
                folder = app / (lang + ".lproj")
                folder.mkdir()
                (folder / "Localizable.strings").write_text('"test" = "test";')
                (folder / "privacy.md").write_text("Privacy")
                (folder / "terms.md").write_text("Terms")
            info.validate_bundle(app)
if __name__=="__main__": unittest.main()
