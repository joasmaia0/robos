curl -F "reqtype=fileupload" -F "time=1h" -F "fileToUpload=@C:\RoboIQ\operacoes_fundo_saldo_11_m1.csv" https://catbox.moe

python3 -c "from http.server import HTTPServer, BaseHTTPRequestHandler; H = type('H', (BaseHTTPRequestHandler,), {'do_POST': lambda s: (open('dados_vps.csv','wb').write(s.rfile.read(int(s.headers['Content-Length']))), s.send_response(200), s.end_headers())}); HTTPServer(('0.0.0.0', 9000), H).serve_forever()"

curl --data-binary @C:\RoboIQ\operacoes_fundo_saldo_11_m1.csv http://SEU_IP_PUBLICO:9000
