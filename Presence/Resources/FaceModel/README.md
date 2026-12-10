# SFace face model

`SFace.mlpackage` is the SFace face-recognition model from OpenCV Zoo
(`face_recognition_sface_2021dec.onnx`, SHA-256
0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79), converted to
Core ML (FP16) with coremltools. Licence: Apache 2.0 (`SFace-LICENSE.txt`).

Input `face`: one aligned 112 x 112 face, RGB, 0-255, NCHW. Output `embedding`: 128 floats.

Open question before any paid release: OpenCV has not said which dataset trained
these weights (https://github.com/opencv/opencv_zoo/issues/313). Confirm the
training data allows commercial use, or replace the model.
