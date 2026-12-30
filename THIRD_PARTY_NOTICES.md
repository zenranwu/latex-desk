# Third-party components

LaTeX Desk source: MIT License (see LICENSE).

The app includes an unmodified copy of LaTeX Workshop 10.19.0 by James Yu and contributors (MIT). Its LICENSE.txt and all dependency license files are retained in Contents/Resources/extensions/james-yu.latex-workshop-10.19.0. Source: https://github.com/James-Yu/LaTeX-Workshop

VS Code and MacTeX are reused from the user's installation and are not redistributed. Their respective licenses apply. LaTeX Workshop and LaTeX Desk are free; no paid service is required.

## Offline dictation

The dictation worker statically links [whisper.cpp 1.9.6 and ggml](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6). The bundled [GGML Q5_0 model](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1) is a quantized conversion of [OpenAI Whisper large-v3-turbo](https://github.com/openai/whisper). Both the [inference code](https://github.com/ggml-org/whisper.cpp/blob/v1.9.6/LICENSE) and the [original model weights](https://github.com/openai/whisper/blob/main/LICENSE) are distributed under the MIT License.

```
MIT License

Copyright (c) 2023-2026 The ggml authors
Copyright (c) 2023 Jeffrey Quesnelle and Bowen Peng
Copyright (c) 2022 OpenAI

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
