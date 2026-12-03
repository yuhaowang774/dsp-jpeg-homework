#!/usr/bin/env python3
"""把 MATLAB 批量实验的结果导出成前端可直接 <script> 引入的数据文件。

数据来源（均由 run_project.m / run_color_experiment.m 生成，不在前端重算）：
    results/measurements.csv             1 图 × 3 采样 × (2 自编 + imwrite) × 10 QF = 70 组
    results/matched_rate_comparison.csv  等码率插值比较（3 采样 × 4 点 = 12 个插值点）
    results/sampling_vs_quality_curve.csv    等体积实验的全 QF 曲线（3 采样 × 60 档 = 180 组）
    results/sampling_vs_quality_matched.csv  等体积插值（3 采样 × 8 个体积 = 24 组）
    results/equal_bpp_raw.csv                等码率分量实测（3 采样 × 25 档 = 75 组，含 Cb/Cr）
    results/equal_bpp_comparison.csv         等 bpp 插值（12 个码率点）
    results/equal_quality_comparison.csv     等画质代价（7 个 PSNR 点）
    results/第一轮实验纪要.md              运行环境、生成时间、耗时

输出：
    web/matlab_results.js  →  window.MATLAB_RESULTS

用法（在仓库根目录）：
    python tools/export_matlab_results.py
"""

import csv
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
MEASUREMENTS = os.path.join(ROOT, 'results', 'measurements.csv')
MATCHED_RATE = os.path.join(ROOT, 'results', 'matched_rate_comparison.csv')
QUANT_DISTORTION = os.path.join(ROOT, 'results', 'quant_distortion.csv')
QF_VALUE = os.path.join(ROOT, 'results', 'qf_value.csv')
SAMPLING_CURVE = os.path.join(ROOT, 'results', 'sampling_vs_quality_curve.csv')
SAMPLING_MATCHED = os.path.join(ROOT, 'results', 'sampling_vs_quality_matched.csv')
EQUAL_BPP_RAW = os.path.join(ROOT, 'results', 'equal_bpp_raw.csv')
EQUAL_BPP_COMPARISON = os.path.join(ROOT, 'results', 'equal_bpp_comparison.csv')
EQUAL_QUALITY_COMPARISON = os.path.join(ROOT, 'results', 'equal_quality_comparison.csv')
DIGEST = os.path.join(ROOT, 'results', '第一轮实验纪要.md')
OUTPUT = os.path.join(ROOT, 'web', 'matlab_results.js')

IMAGE = ('demo_photo_1024_page', '1024×1024 风景照片', '风景')

# 顺序即前端绘图顺序：与 results/figures/02_rate_distortion.png 的三块面板一致
SUBSAMPLINGS = [
    ('444', '4:4:4 不降采样', '4:4:4'),
    ('422', '4:2:2 水平减半', '4:2:2'),
    ('420', '4:2:0 水平垂直都减半', '4:2:0'),
]
METHODS = [
    ('custom_jpeg', '自编：频率加权'),
    ('custom_uniform', '自编：等步长'),
    ('matlab_jpeg', 'MATLAB imwrite'),
]


def read_digest():
    """从纪要里取运行环境、生成时间与耗时；缺失时留空，不影响数据本身。"""
    meta = {'environment': '', 'generatedAt': '', 'elapsedSeconds': None}
    if not os.path.exists(DIGEST):
        return meta
    with open(DIGEST, encoding='utf-8') as handle:
        text = handle.read()
    for line in text.splitlines():
        if line.startswith('- 运行环境：'):
            meta['environment'] = line.split('：', 1)[1].strip().rstrip('。')
        elif line.startswith('- 生成时间'):
            meta['generatedAt'] = line.split('：', 1)[1].strip().rstrip('。')
        elif line.startswith('- 本轮耗时'):
            matched = re.search(r'([\d.]+)\s*秒', line)
            if matched:
                meta['elapsedSeconds'] = float(matched.group(1))
    return meta


def round_number(value, digits=4):
    number = round(float(value), digits)
    # 避免导出 -0.0
    return 0.0 if number == 0 else number


def maybe_int(value):
    """MATLAB imwrite 那一路拿不到熵位/零系数，CSV 里是 NaN，这里导出为 null。"""
    text = str(value).strip().lower()
    if text in ('', 'nan', 'na'):
        return None
    return int(float(value))


def maybe_number(value, digits=6):
    text = str(value).strip().lower()
    if text in ('', 'nan', 'na'):
        return None
    return round_number(value, digits)


def read_measurements():
    subsampling_index = {key: index for index, (key, _full, _short) in enumerate(SUBSAMPLINGS)}
    method_index = {key: index for index, (key, _label) in enumerate(METHODS)}
    rows = []
    with open(MEASUREMENTS, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            image = record['Image'].strip()
            if image != IMAGE[0]:
                raise SystemExit('未知的图像：%s' % image)
            method = record['Method'].strip()
            subsampling = record['Subsampling'].strip()
            if method not in method_index:
                raise SystemExit('未知的 Method：%s' % method)
            if subsampling not in subsampling_index:
                raise SystemExit('未知的 Subsampling：%s' % subsampling)
            rows.append({
                'subsampling': subsampling_index[subsampling],
                'method': method_index[method],
                'quality': int(record['Quality']),
                'fileBytes': int(record['FileBytes']),
                'bpp': round_number(record['BPP'], 6),
                'compressionRatio': round_number(record['CompressionRatio'], 4),
                'psnr': round_number(record['PSNR'], 4),
                'yPsnr': maybe_number(record['YPSNR'], 4),
                'zeroFraction': maybe_number(record['ZeroFraction'], 6),
                'entropyBits': maybe_int(record['EntropyBits']),
            })
    rows.sort(key=lambda row: (row['subsampling'], row['method'], row['quality']))
    return rows


def read_matched_rate():
    subsampling_index = {key: index for index, (key, _full, _short) in enumerate(SUBSAMPLINGS)}
    rows = []
    with open(MATCHED_RATE, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            image = record['Image'].strip()
            if image != IMAGE[0]:
                raise SystemExit('等码率表出现未知图像：%s' % image)
            subsampling = record['Subsampling'].strip()
            if subsampling not in subsampling_index:
                raise SystemExit('等码率表出现未知采样：%s' % subsampling)
            rows.append({
                'subsampling': subsampling_index[subsampling],
                'targetBpp': round_number(record['TargetBPP'], 4),
                'weightedPsnr': round_number(record['WeightedPSNR'], 4),
                'uniformPsnr': round_number(record['UniformPSNR'], 4),
                'deltaPsnr': round_number(record['DeltaPSNR'], 4),
            })
    rows.sort(key=lambda row: (row['subsampling'], row['targetBpp']))
    return rows


def read_quant_distortion():
    """11 章同款的量化失真实验（src/quant_distortion_experiment.m）：12 档 × 四条指标。

    文件缺失时返回 None，前端会提示“未生成”，不阻断其余数据的导出。
    """
    if not os.path.exists(QUANT_DISTORTION):
        return None
    rows = []
    with open(QUANT_DISTORTION, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            rows.append({
                'quality': int(record['Quality']),
                'coefRms': round_number(record['CoefRms'], 4),
                'psnr': round_number(record['PSNR'], 4),
                'blockiness': round_number(record['Blockiness'], 4),
                'ringing': round_number(record['Ringing'], 4),
                'maxError': round_number(record['MaxError'], 4),
            })
    rows.sort(key=lambda row: row['quality'])
    return {
        'source': 'results/quant_distortion.csv',
        'size': 192,
        'rows': rows,
    }


def read_qf_value():
    """12 章 QF 性价比实验（src/qf_value_experiment.m）：20 档 QF 的体积 / 画质 / 边际收益。

    文件缺失时返回 None，前端会提示“未生成”，不阻断其余数据的导出。
    """
    if not os.path.exists(QF_VALUE):
        return None
    rows = []
    with open(QF_VALUE, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            rows.append({
                'quality': int(record['Quality']),
                'bpp': round_number(record['BPP'], 6),
                'fileBytes': int(record['FileBytes']),
                'compressionRatio': round_number(record['CompressionRatio'], 4),
                'psnr': round_number(record['PSNR'], 4),
                'ssim': maybe_number(record.get('SSIM', ''), 6),
                'deltaPsnr': maybe_number(record['DeltaPSNR'], 4),
                'deltaBytesPercent': maybe_number(record['DeltaBytesPercent'], 4),
                'dbPer10Percent': maybe_number(record['DBPer10Percent'], 4),
                'bytesPercentPerDb': maybe_number(record['BytesPercentPerDB'], 4),
            })
    rows.sort(key=lambda row: row['quality'])
    return {
        'source': 'results/qf_value.csv',
        'subsampling': '420',
        'rows': rows,
    }


def read_sampling_quality():
    """13 章实验五：等体积下色度抽样 vs 量化质量（src/sampling_vs_quality_experiment.m）。

    curve 是三种采样各自从 QF 1 扫到 100 的实测点（3 × 60 = 180 组），
    matched 是在三条曲线公共体积区间内做线性插值得到的等体积比较（3 × 8 = 24 组）。
    插值点不是额外实测点，前端只画、不再插一次，避免两处口径不一致。
    """
    if not (os.path.exists(SAMPLING_CURVE) and os.path.exists(SAMPLING_MATCHED)):
        return None
    curve = []
    with open(SAMPLING_CURVE, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            curve.append({
                'subsampling': record['Subsampling'],
                'quality': int(record['Quality']),
                'fileBytes': int(record['FileBytes']),
                'bpp': round_number(record['BPP'], 6),
                'psnr': round_number(record['PSNR'], 4),
                'yPsnr': round_number(record['YPSNR'], 4),
                'ssim': round_number(record['SSIM'], 6),
            })
    matched = []
    with open(SAMPLING_MATCHED, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            matched.append({
                'targetKB': int(float(record['TargetKB'])),
                'targetBPP': round_number(record['TargetBPP'], 6),
                'subsampling': record['Subsampling'],
                'interpPsnr': round_number(record['InterpPSNR'], 4),
                'interpSsim': round_number(record['InterpSSIM'], 6),
                'interpYPsnr': round_number(record['InterpYPSNR'], 4),
                'nearestQuality': int(record['NearestQuality']),
                'nearestFileBytes': int(record['NearestFileBytes']),
                'nearestPsnr': round_number(record['NearestPSNR'], 4),
                'nearestSsim': round_number(record['NearestSSIM'], 6),
                'nearestYPsnr': round_number(record['NearestYPSNR'], 4),
                'bestByPsnr': record['BestByPSNR'] == '1',
                'deltaPsnrTo444': round_number(record['DeltaPSNRto444'], 4),
                'deltaSsimTo444': round_number(record['DeltaSSIMto444'], 6),
            })
    curve.sort(key=lambda row: (row['subsampling'], row['quality']))
    matched.sort(key=lambda row: (row['targetKB'], row['subsampling']))
    return {
        'source': {'curve': 'results/sampling_vs_quality_curve.csv',
                   'matched': 'results/sampling_vs_quality_matched.csv'},
        'width': 1024,
        'height': 1024,
        'curve': curve,
        'matched': matched,
    }


def read_equal_bpp():
    """13.2 章实验五补充页：色度误差地板与等画质代价（src/equal_bpp_subsampling_experiment.m）。

    raw 是 3 采样 × 25 档 QF 的实测点，比 13.1 的扫描多记了两列
    CbPSNR/CrPSNR（上采样后的全分辨率色度平面对原图比），用来定位
    「色度被下采样封顶」这一步；
    comparison 是三条曲线公共码率区间内的等 bpp 插值；
    quality 是反方向的等画质比较：达到同一 PSNR，另两种采样要多花多少体积。
    """
    if not (os.path.exists(EQUAL_BPP_RAW) and os.path.exists(EQUAL_BPP_COMPARISON)
            and os.path.exists(EQUAL_QUALITY_COMPARISON)):
        return None
    raw = []
    with open(EQUAL_BPP_RAW, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            raw.append({
                'subsampling': record['Subsampling'].strip(),
                'quality': int(record['Quality']),
                'fileBytes': int(record['FileBytes']),
                'bpp': round_number(record['BPP'], 6),
                'psnr': round_number(record['PSNR'], 4),
                'yPsnr': round_number(record['YPSNR'], 4),
                'cbPsnr': round_number(record['CbPSNR'], 4),
                'crPsnr': round_number(record['CrPSNR'], 4),
            })
    comparison = []
    with open(EQUAL_BPP_COMPARISON, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            comparison.append({
                'targetBpp': round_number(record['TargetBPP'], 6),
                'psnr444': round_number(record['PSNR444'], 4),
                'psnr422': round_number(record['PSNR422'], 4),
                'psnr420': round_number(record['PSNR420'], 4),
                'delta422': round_number(record['Delta422vs444'], 4),
                'delta420': round_number(record['Delta420vs444'], 4),
                'y444': round_number(record['Y444'], 4),
                'y422': round_number(record['Y422'], 4),
                'y420': round_number(record['Y420'], 4),
                'cb444': round_number(record['Cb444'], 4),
                'cb422': round_number(record['Cb422'], 4),
                'cb420': round_number(record['Cb420'], 4),
                'best': record['Best'].strip(),
            })
    quality = []
    with open(EQUAL_QUALITY_COMPARISON, encoding='utf-8-sig', newline='') as handle:
        for record in csv.DictReader(handle):
            quality.append({
                'targetPsnr': round_number(record['TargetPSNR'], 2),
                'bpp444': round_number(record['BPP444'], 6),
                'bpp422': round_number(record['BPP422'], 6),
                'bpp420': round_number(record['BPP420'], 6),
                'overhead422': round_number(record['BytesOverhead422Percent'], 2),
                'overhead420': round_number(record['BytesOverhead420Percent'], 2),
            })
    raw.sort(key=lambda row: (row['subsampling'], row['quality']))
    comparison.sort(key=lambda row: row['targetBpp'])
    quality.sort(key=lambda row: row['targetPsnr'])
    return {
        'source': {'raw': 'results/equal_bpp_raw.csv',
                   'comparison': 'results/equal_bpp_comparison.csv',
                   'quality': 'results/equal_quality_comparison.csv'},
        'width': 1024,
        'height': 1024,
        'raw': raw,
        'comparison': comparison,
        'quality': quality,
    }


def main():
    meta = read_digest()
    rows = read_measurements()
    matched = read_matched_rate()
    if len(rows) != 70:
        raise SystemExit('实测组数应为 70（60 组自编 + 10 组 imwrite），实际 %d' % len(rows))
    if len(matched) != 12:
        raise SystemExit('等码率插值点应为 12（3 采样 × 4 点），实际 %d' % len(matched))

    payload = {
        'source': {
            'measurements': 'results/measurements.csv',
            'matchedRate': 'results/matched_rate_comparison.csv',
            'quantDistortion': 'results/quant_distortion.csv',
            'qfValue': 'results/qf_value.csv',
            'samplingQuality': 'results/sampling_vs_quality_curve.csv + results/sampling_vs_quality_matched.csv',
            'equalBpp': 'results/equal_bpp_raw.csv + results/equal_bpp_comparison.csv + results/equal_quality_comparison.csv',
            'digest': 'results/第一轮实验纪要.md',
        },
        'environment': meta['environment'],
        'generatedAt': meta['generatedAt'],
        'elapsedSeconds': meta['elapsedSeconds'],
        'image': {'key': IMAGE[0], 'label': IMAGE[1], 'short': IMAGE[2]},
        'subsamplings': [{'key': key, 'label': full, 'short': short}
                         for key, full, short in SUBSAMPLINGS],
        'methods': [{'key': key, 'label': label} for key, label in METHODS],
        'qualities': sorted({row['quality'] for row in rows}),
        'rows': rows,
        'matchedRate': matched,
        'quantDistortion': read_quant_distortion(),
        'qfValue': read_qf_value(),
        'samplingQuality': read_sampling_quality(),
        'equalBpp': read_equal_bpp(),
    }

    text = ('/* 由 tools/export_matlab_results.py 从 results/*.csv 自动生成，请勿手工修改。 */\n'
            'window.MATLAB_RESULTS = '
            + json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
            + ';\n')
    with open(OUTPUT, 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(text)

    qualities = payload['qualities']
    print('wrote %s' % os.path.relpath(OUTPUT, ROOT))
    print('  %d measurements | %d subsampling x %d qualities x %d methods'
          % (len(rows), len(SUBSAMPLINGS), len(qualities), len(METHODS)))
    print('  %d matched-rate points | %s' % (len(matched), meta['generatedAt'] or '无时间戳'))


if __name__ == '__main__':
    sys.exit(main())
