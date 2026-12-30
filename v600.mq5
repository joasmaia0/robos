cd C:\Users\Administrator\Downloads
python-3.12.9-amd64.exe /passive InstallAllUsers=1 PrependPath=1

reg add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Installer" /v DisableMSI /t REG_DWORD /d 0 /f
python-3.12.9-amd64.exe /passive InstallAllUsers=1 PrependPath=1
