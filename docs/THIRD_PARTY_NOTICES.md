# Third party notices

## m1ddc

The DDC/CI packet structure, dynamic IOAVService transport and association of
CoreGraphics display locations with IORegistry framebuffer/DCP proxy groups in
`Sources/ScreenHardware/DDCController.swift` are adapted from the MIT licensed
[m1ddc project](https://github.com/waydabber/m1ddc).

Upstream references:

- https://github.com/waydabber/m1ddc/blob/main/sources/i2c.m
- https://github.com/waydabber/m1ddc/blob/main/sources/ioregistry.m
- https://github.com/waydabber/m1ddc/blob/main/headers/ioregistry.h
- https://github.com/waydabber/m1ddc/blob/main/LICENSE

The app's backend adds strict reply validation, exact display-node cross-checks,
explicit rejection of ambiguous routes, and optional runtime symbol loading.
It does not include Lunar source code, resources or paid components.

MIT License

Copyright (c) 2021 waydabber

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
