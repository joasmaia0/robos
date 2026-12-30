netsh advfirewall firewall add rule name="TempHTTP" dir=in action=allow protocol=TCP localport=8080
python -m http.server 8080

netsh advfirewall firewall delete rule name="TempHTTP"
