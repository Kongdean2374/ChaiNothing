import importlib.util, pathlib, unittest
root=pathlib.Path(__file__).resolve().parent
def load(name):
    spec=importlib.util.spec_from_file_location(name,root/(name+".py"))
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m
info=load("validate-app-info")
upload=load("upload-testflight")
class ReleaseMetadata(unittest.TestCase):
    def test_orientations(self):
        valid={"CFBundleIdentifier":"cc.chaihome.nothing","UIDeviceFamily":[1,2],"UISupportedInterfaceOrientations":list(info.PAD),"UISupportedInterfaceOrientations~iphone":list(info.PHONE),"UISupportedInterfaceOrientations~ipad":list(info.PAD)}
        info.validate(valid)
        for override in [{"UISupportedInterfaceOrientations~ipad":[]},{"UISupportedInterfaceOrientations":[]},{"UIDeviceFamily":[1]},{"UIRequiresFullScreen":True}]:
            with self.assertRaises(ValueError): info.validate(valid|override)
    def test_upload(self):
        self.assertTrue(upload.accepted(0,"UPLOAD SUCCEEDED with no errors"))
        self.assertFalse(upload.accepted(0,"UPLOAD FAILED with 1 error\nValidation failed (409)"))
        self.assertFalse(upload.accepted(0,"UPLOAD SUCCEEDED\nERROR: rejected"))
        self.assertFalse(upload.accepted(1,"UPLOAD SUCCEEDED"))
        self.assertFalse(upload.accepted(0,""))
if __name__=="__main__": unittest.main()
