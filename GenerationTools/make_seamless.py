#!/usr/bin/env python3
"""Делает текстуру бесшовной: offset на полразмера + кроссфейд краёв.
Проверка: средний diff противоположных краёв vs внутренних соседних."""
import sys
import numpy as np
from PIL import Image

def seam_stats(a):
    lr = np.abs(a[:, -1].astype(int) - a[:, 0].astype(int)).mean()
    tb = np.abs(a[-1, :].astype(int) - a[0, :].astype(int)).mean()
    inner = np.abs(a[:, a.shape[1]//2].astype(int) - a[:, a.shape[1]//2-1].astype(int)).mean()
    return lr, tb, inner

def make_seamless(im, blend=160):
    a = np.asarray(im.convert('RGB')).astype(np.float32)
    h, w, _ = a.shape
    offset = np.roll(a, (h // 2, w // 2), axis=(0, 1))
    yy, xx = np.mgrid[0:h, 0:w]
    alpha = (np.sin(np.pi * xx / w) * np.sin(np.pi * yy / h)) ** 0.7
    alpha = alpha[:, :, None].astype(np.float32)
    out = a * alpha + offset * (1.0 - alpha)
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8))

if __name__ == '__main__':
    src, dst = sys.argv[1], sys.argv[2]
    im = Image.open(src)
    print('before lr/tb/inner:', [round(x, 1) for x in seam_stats(np.asarray(im.convert('RGB')))])
    out = make_seamless(im)
    print('after  lr/tb/inner:', [round(x, 1) for x in seam_stats(np.asarray(out))])
    out.save(dst)
    # контактный лист 3x3 для визуальной проверки
    sheet = Image.new('RGB', (out.width * 3 // 2, out.height * 3 // 2))
    small = out.resize((out.width // 2, out.height // 2))
    for i in range(3):
        for j in range(3):
            sheet.paste(small, (i * small.width, j * small.height))
    sheet.save('/tmp/seamless_3x3.png')
    print('saved', dst, 'sheet /tmp/seamless_3x3.png')
