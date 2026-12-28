# 试用 LaTeX Desk

在首页点 **Import ZIP**，选择 [LaTeX-Desk-Examples-0.6.4.zip](https://github.com/zenranwu/latex-desk/releases/download/v0.6.4/LaTeX-Desk-Examples-0.6.4.zip)。不用解压。导入后，库里会多出三个项目文件夹。示例使用虚构的作者、数据和稿件。

## 1. Hello LaTeX Desk · 试一次双向定位

打开 [main.tex](hello/main.tex)。把 `Your Name` 换成一个笔名，等窗口底部显示 **Saved**。按 **⌘S** 编译，双击 PDF 上的笔名回到源码。点 **History**，选中刚才的版本，即可查看名字的变化。

## 2. Cavity optics · 分别编译正文和补充材料

这是 [README 首图](../docs/images/writing.png) 中的项目。[正文](cavity-optics/main.tex) 和 [补充材料](cavity-optics/supplement.tex) 共用 [optics.sty](cavity-optics/optics.sty)，但有各自的标题和 PDF。先打开正文，按 **⌘0** 回到首页，再点击同一项目的 `supplement.tex`。

想看看曲线怎么画出来，可以在正文项目里打开 [figures/response.tex](cavity-optics/figures/response.tex)，把 `\def\shiftMHz{1.4}` 改为 `\def\shiftMHz{2.0}`，再编译正文。绿色实线的峰向左移动，紫色虚线保持原位。正文中的数值和补充材料里的表格是手写的，试完请把参数改回 `1.4`。

## 3. Revision practice · 核对两处修改

[main.tex](revision/main.tex) 中的摘要用了 `maximum`，而 [chapter.tex](revision/chapter.tex) 的结论用了 `signal`。打开 `main.tex`，点 **AI**，保持 **Project** 和 **Review**，发送下面的要求。

> 把摘要里的 “maximum” 和结论里的 “signal” 统一为 “transmission peak”。只修改这两处，保留公式和其他句子。

对照[预览示例](../docs/images/project-chat.png)，检查两份文件的差异。点 **Apply all** 后查看新 PDF，也可点 **Discard** 放弃修改。此步骤会向所选服务发送请求，可能产生用量。也可以手动修改两个文件，再用 **History** 核对。

---

本地打包可在仓库根目录运行 `python3 examples/package.py examples.zip`。脚本只收录指定的七个源文件，并为每个项目生成独立的内层 ZIP。请使用尚不存在的输出文件名。

[返回 LaTeX Desk](../README.md)
