#!/usr/bin/env python3
"""Writes Source/YTMUKTVModelOffsets.h: where each part of GAME that YTMUKTVModel.m needs is in the official
file GAME-1.0.3-small-onnx.zip. Only needed for another version of the file.

    pip install onnx
    python3 tools/game_offsets.py GAME-1.0.3-small-onnx.zip > Source/YTMUKTVModelOffsets.h
"""
import hashlib
import struct
import sys
import zipfile

import onnx

HEAD = 64


def forward(name, norm, scale):
    return [f'{name[0]}{norm}/', f'{name[0]}{name[1]}/ln1/', f'{name[0]}{name[1]}/ln2/', f'{name[0]}{scale}/']


def convolutions(layer, stream):
    c, end = f'{layer}attn/c{stream}/', stream
    return [f'{layer}attn/c_norm{end}/', c + 'pw1/', c + 'norm/', c + 'dw/', c + 'pw2/', f'{layer}attn/merge_dw_conv{end}/', f'{layer}attn/merge_linear{end}/']


def plain(layer):
    attention = [f'{layer}attn/{x}/' for x in ('a_norm', 'attn/q_linear', 'attn/kv_linear', 'attn/out_linear')]
    return forward((layer, 'ffn1'), 'norm1', 'lay_scale1') + attention + convolutions(layer, '') + [layer + 'lay_scale2/'] + forward((layer, 'ffn2'), 'norm2', 'lay_scale3')


def joint(layer, stream, is_last):
    s = '_' + stream
    names = forward((layer, 'ffn1' + s), 'norm_ffn1' + s, 'lay_scale_ffn1' + s)
    names += [f'{layer}attn/jattn/{stream}_{x}/' for x in ('norm', 'qkv', 'q_norm', 'k_norm')]
    if is_last:
        return names
    names += [f'{layer}attn/jattn/{stream}_out/'] + convolutions(layer, s) + [f'{layer}lay_scale_jpac{s}/']
    return names + forward((layer, 'ffn2' + s), 'norm_ffn2' + s, 'lay_scale_ffn2' + s)


def order():
    yield 'encoder', ['=/to_spectrogram/Constant_10_output_0', '=/to_spectrogram/Constant_12_output_0', '/spectrogram_projection/', '/encoder/input_proj/'] \
        + sum((plain(f'/encoder/layers.{i}/') for i in range(4)), []) + ['/encoder/output_norm/', '/encoder/output_proj/']
    yield 'segmenter', ['=model.model.noise_embedding.embedding.weight', '=model.model.language_embedding.weight', '/time_embedding/time_embedding.0/', '/time_embedding/time_embedding.2/', '/segmenter/input_proj/'] \
        + sum((plain(f'/segmenter/layers.{i}/') for i in range(8)), []) + ['/segmenter/output_norm/', '/segmenter/output_proj/']
    layers = sum((joint(f'/estimator/layers.{i}/', 'x', i == 3) + joint(f'/estimator/layers.{i}/', 'pool', False) for i in range(4)), [])
    yield 'estimator', ['=model.model.region_embedding.embedding.weight', '=onnx::Expand_4997', '/estimator/input_proj/'] + layers + ['/estimator/output_norm_pool/', '/estimator/output_proj_pool/']


def main(path):
    data = open(path, 'rb').read()
    archive = zipfile.ZipFile(path)
    files, parts, total = [], [], 0
    for index, (name, names) in enumerate(order()):
        info = next(x for x in archive.infolist() if x.filename.endswith(f'/{name}.onnx'))
        name_length, extra_length = struct.unpack_from('<HH', data, info.header_offset + 26)
        content = archive.read(info)
        files.append((info.header_offset + 30 + name_length + extra_length, info.compress_size, info.file_size))
        graph = onnx.load_from_string(content).graph
        tensors = {x.name: x for x in graph.initializer}
        used = []
        for wanted in names:
            if wanted[0] == '=':
                found = [wanted[1:]]
            else:
                found = [i for x in graph.node if x.name.startswith(wanted) and x.op_type in ('MatMul', 'Conv', 'Mul', 'Add')
                         for i in x.input if i in tensors and len(tensors[i].raw_data) >= 4 and tensors[i].data_type == 1 and tensors[i].dims]
                assert 1 <= len(found) <= 2, (wanted, found)
                found.sort(key=lambda x: x.endswith('.bias'))
            used += found
        assert len(set(used)) == len(used)
        for x in used:
            raw = tensors[x].raw_data
            assert content.count(raw) == 1, x
            parts.append((index, content.find(raw), len(raw) // 4))
            total += len(raw) // 4
    print('// Made by tools/game_offsets.py')
    print(f'static const char *const kSum = "{hashlib.sha256(data).hexdigest()}";')
    print(f'enum {{ kFileSize = {len(data)}, kFloats = {total} }};')
    print('static const struct { uint32_t start, packed, size; } kFiles[] = {' + ', '.join('{%d, %d, %d}' % x for x in files) + '};')
    print('static const struct { uint32_t file, start, count; } kParts[] = {')
    for i in range(0, len(parts), 8):
        print('    ' + ' '.join('{%d, %d, %d},' % x for x in parts[i:i + 8]))
    print('};')


main(sys.argv[1])
