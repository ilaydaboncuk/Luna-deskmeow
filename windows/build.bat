@echo off
rem Luna masaustu kedisi - Windows derleme ve baslatma
cd /d "%~dp0"
set FW=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319
if not exist "%FW%\csc.exe" set FW=%WINDIR%\Microsoft.NET\Framework\v4.0.30319
if not exist "%FW%\csc.exe" (
  echo .NET Framework 4 derleyicisi bulunamadi: %FW%\csc.exe
  pause
  exit /b 1
)
taskkill /im Luna.exe /f >nul 2>&1
"%FW%\csc.exe" /nologo /target:winexe /optimize+ /out:Luna.exe ^
  /r:"%FW%\WPF\PresentationCore.dll" /r:"%FW%\WPF\PresentationFramework.dll" /r:"%FW%\WPF\WindowsBase.dll" ^
  /r:"%FW%\System.Xaml.dll" /r:"%FW%\System.Windows.Forms.dll" /r:"%FW%\System.Drawing.dll" Luna.cs
if errorlevel 1 (
  echo.
  echo Derleme basarisiz oldu. Lutfen yukaridaki hata mesajinin ekran goruntusunu gonderin.
  pause
  exit /b 1
)
start "" "%~dp0Luna.exe"
