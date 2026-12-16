"""仅导入已核验的 AI Studio 日元数据。无需密钥，禁止将网页、Cookie 或凭据传给本工具。"""
from argparse import ArgumentParser
import json
import os
from pathlib import Path
import re
import tempfile
import time


def valid_amount(value):
    if not re.fullmatch(r'(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,9})?', value):
        raise ValueError('请使用日元数字，勿含千位逗号、单位或负号')
    return value


def write_reading(folder, grant, prepay):
    row = dict(recordedAt=time.time(), grantJPY=valid_amount(grant), prepaidJPY=valid_amount(prepay))
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    if folder.is_symlink():
        raise ValueError('缓存目录无效')
    target = folder / 'studio-balances.json'
    with tempfile.NamedTemporaryFile(mode='w', dir=folder, delete=False) as handle:
        json.dump(row, handle)
    os.replace(handle.name, target)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('--grant-jpy', required=True, type=valid_amount, help='符合条件的 GCP 赠金可用余额')
    parser.add_argument('--prepaid-jpy', required=True, type=valid_amount, help='预付费余额')
    args = parser.parse_args()
    write_reading(Path.home() / 'Library/Application Support/APIUsageCard', args.grant_jpy, args.prepaid_jpy)
    print('已提交两项官网读数，运行中的卡片将在一分钟内读取。')
