"""Rome timestamps with DST, including Windows without Python tzdata."""  #罗马时间戳、支持夏令时，兼容没有 tzdata 的 Windows
from datetime import datetime, timezone     #datetime：时间对象；timezone：UTC 时区
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError  #ZoneInfo：时区信息；ZoneInfoNotFoundError：时区信息未找到错误
import os       #os：操作系统模块：判断操作系统
import re       #re：正则表达式模块：用于匹配时间戳
import subprocess  #subprocess：子进程模块，用于执行外部命令，调用 PowerShell（Windows 兜底方案）

def rome_iso(value=None):       #rome_iso：罗马时间戳转换函数
    stamp = re.sub(r'(\.\d{6})\d+(?=[+-]\d\d:\d\d$)', r'\1', value.replace('Z', '+00:00')) if value else None 
    #如果输入有 Z，先替换成 +00:00（UTC）；
    #正则：把超长微秒截断，只保留 6 位微秒，避免解析报错；
    #没有传 value 时 stamp = None。
    instant = datetime.now(timezone.utc) if stamp is None else datetime.fromisoformat(stamp)
    #不传输入：取当前 UTC 时间；
    #传了 stamp：用 fromisoformat 解析成带时区的时间对象。
    if instant.tzinfo is None:      #如果解析后的时间对象没有时区信息，报错。
        raise ValueError('Timestamp conversion requires an explicit source timezone')  
        #有时区信息：转换为罗马时间戳。
    try:
        return instant.astimezone(ZoneInfo('Europe/Rome')).isoformat(timespec='seconds')
        #如果时区信息是 Rome/Rome，直接转换为罗马时间戳。
    except ZoneInfoNotFoundError:
        if os.name != 'nt':
            raise
        # Windows W. Europe Standard Time includes Rome and its DST rules.
        stamp = instant.astimezone(timezone.utc).isoformat(timespec='seconds')
        #如果时区信息不是 Rome/Rome，用 PowerShell 转换为 W. Europe Standard Time。
        #再转换为罗马时间戳。
        command = ("[TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTimeOffset]::Parse('"
                   + stamp + "'), 'W. Europe Standard Time').ToString('yyyy-MM-ddTHH:mm:sszzz')")
        #执行 PowerShell 命令，返回罗马时间戳。
        return subprocess.check_output(['powershell.exe','-NoProfile','-NonInteractive','-Command',command],
                                       encoding='ascii',creationflags=subprocess.CREATE_NO_WINDOW).strip()
                                        #返回罗马时间戳，去掉首尾空格。
