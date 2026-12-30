netsh advfirewall firewall add rule name="TempHTTP" dir=in action=allow protocol=TCP localport=8080
python -m http.server 8080

netsh advfirewall firewall delete rule name="TempHTTP"

curl -H "X-Vps-Token: joas_contabo_2026_seguro" -F "arquivo=@C:\RoboIQ\operacoes_fundo_saldo_11_m1.csv" https://correnet.com.br/api/vps-csv

dir C:\RoboIQ\*.csv

python C:\RoboIQ\robo_fundo11.py

curl -H "X-Vps-Token: joas_contabo_2026_seguro" -F "arquivo=@C:\Users\Administrator\operacoes_fundo_saldo_11_m1.csv" https://correnet.com.br/api/vps-csv
