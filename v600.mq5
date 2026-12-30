import time
import sys
import csv
import os
from datetime import datetime
from iqoptionapi.stable_api import IQ_Option
import iqoptionapi.global_value as global_value

# ==============================================================================
# ⚙️ CONFIGURAÇÃO VPS CONTABO — VIRADA POR FUNDO DE SALDO (+R$ 11,00 DO FUNDO)
# ==============================================================================
SSID_NAVEGADOR = "COLE_SEU_SSID_AQUI"  # Atualize com o cookie 'ssid' atual do navegador

TIPO_CONTA = "PRACTICE"               # Mantenha "PRACTICE" (Demo) enquanto valida na VPS!
ATIVO = "EURUSD-OTC"                  # Ativo operado
VALOR_ENTRADA = 2.00                  # Mão fixa
EXPIRACAO_MIN = 1                     # Expiração 1 minuto (M1)

GANHO_FUNDO_VIRADA = 11.00            # Ao subir +R$ 11,00 a partir do menor saldo, inverte!
STOP_WIN = 55.00                      # Meta final de lucro na sessão
STOP_LOSS = 30.00                     # Limite máximo de perda na sessão

SEGUNDO_MIN_ENTRADA = 1
SEGUNDO_MAX_ENTRADA = 28

PASTA_ATUAL = os.path.dirname(os.path.abspath(__file__))
ARQUIVO_LOG_CSV = os.path.join(PASTA_ATUAL, "operacoes_fundo_saldo_11_m1.csv")

# ==============================================================================
# 🔌 CONEXÃO, LOGS E DISPARO HÍBRIDO
# ==============================================================================
def inicializar_csv():
    arquivo_existe = os.path.isfile(ARQUIVO_LOG_CSV)
    with open(ARQUIVO_LOG_CSV, mode="a", newline="", encoding="utf-8") as f:
        writer = csv.writer(f, delimiter=";")
        if not arquivo_existe:
            writer.writerow([
                "Data_Hora", "Ciclo", "Fase_Modo", "Ativo", "Modalidade", "Direcao",
                "Segundo_Vela", "Close_Anterior", "Preco_Entrada", "ID_Ordem", "Resultado",
                "Lucro_Op", "Fundo_Ciclo", "Saldo_Atual", "Lucro_Sessao"
            ])

def registrar_csv(ciclo, fase_modo, ativo, mod, direcao, seg, close_ant, preco_ent, id_ordem, res, lucro_op, fundo_ciclo, saldo_atual, lucro_sessao):
    with open(ARQUIVO_LOG_CSV, mode="a", newline="", encoding="utf-8") as f:
        writer = csv.writer(f, delimiter=";")
        writer.writerow([
            datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            ciclo, fase_modo, ativo, mod, direcao.upper(), seg,
            f"{close_ant:.5f}", f"{preco_ent:.5f}",
            id_ordem, res, f"{lucro_op:.2f}", f"{fundo_ciclo:.2f}", f"{saldo_atual:.2f}", f"{lucro_sessao:.2f}"
        ])

def conectar():
    print(f"[{datetime.now().strftime('%H:%M:%S')}] Conectando à IQ Option na VPS Contabo...")
    api = IQ_Option("", "")
    global_value.SSID = SSID_NAVEGADOR
    api.connect()
    time.sleep(2)

    if not api.check_connect():
        print("❌ Falha na conexão. Atualize o cookie SSID no navegador e cole no script.")
        sys.exit(1)

    api.change_balance(TIPO_CONTA)
    time.sleep(1)
    saldo = float(api.get_balance())
    print(f"✅ Conectado! Carteira: {TIPO_CONTA} | Saldo Atual: {saldo:.2f}")
    return api, saldo

def verificar_conexao(api):
    if not api.check_connect():
        print(f"\n⚠️ [{datetime.now().strftime('%H:%M:%S')}] Reconectando WebSocket via SSID...")
        global_value.SSID = SSID_NAVEGADOR
        api.connect()
        time.sleep(1.5)
        api.change_balance(TIPO_CONTA)
        time.sleep(0.5)

def enviar_ordem_hibrida(api, valor, ativo, direcao, expiracao):
    status_bin, id_bin = api.buy(valor, ativo, direcao, expiracao)
    if status_bin and isinstance(id_bin, int):
        return True, id_bin, "BINARIA"

    if hasattr(api, "buy_digital_spot_v2"):
        status_dig, id_dig = api.buy_digital_spot_v2(ativo, valor, direcao, expiracao)
    else:
        status_dig, id_dig = api.buy_digital_spot(ativo, valor, direcao, expiracao)

    if status_dig and isinstance(id_dig, int):
        return True, id_dig, "DIGITAL"

    return False, f"Bin:{id_bin} | Dig:{id_dig}", "NENHUMA"

def aguardar_resultado(api, id_ordem, modalidade):
    inicio = time.time()
    if modalidade == "BINARIA":
        while True:
            try:
                if id_ordem in api.api.socket_option_closed:
                    dados = api.api.socket_option_closed[id_ordem]
                    win_status = dados.get("msg", {}).get("win", "")
                    valor_ganho = float(dados.get("msg", {}).get("win_amount", 0))
                    if win_status == "win":
                        return valor_ganho - VALOR_ENTRADA
                    elif win_status == "loose":
                        return -VALOR_ENTRADA
                    else:
                        return 0.0
            except Exception:
                pass

            if time.time() - inicio > 75:
                try:
                    hist = api.get_optioninfo_v2(10)
                    for op in hist.get("msg", {}).get("closed_options", []):
                        if op.get("id") == [id_ordem] or op.get("id") == id_ordem:
                            return float(op.get("win_amount", 0)) - VALOR_ENTRADA
                except Exception:
                    pass
                return 0.0
            time.sleep(0.4)
    else:
        while True:
            check, valor = api.check_win_digital_v2(id_ordem)
            if check:
                return float(valor)
            if time.time() - inicio > 75:
                return 0.0
            time.sleep(0.4)

          # ==============================================================================
# 🚀 MOTOR PRINCIPAL
# ==============================================================================
def iniciar_robo():
    inicializar_csv()
    api, saldo_inicial = conectar()
    api.start_candles_stream(ATIVO, 60, 10)
    time.sleep(2)

    saldo_atual = saldo_inicial
    fundo_ciclo = saldo_inicial
    lucro_sessao = 0.0
    wins, losses, empates = 0, 0, 0
    id_candle_operado = None
    ciclo_atual = 0

    print(f"🚀 Robô ativo 24h em {ATIVO} | Log salvo em: {ARQUIVO_LOG_CSV}")

    while True:
        try:
            verificar_conexao(api)

            if saldo_atual < fundo_ciclo:
                fundo_ciclo = saldo_atual

            alvo_virada = fundo_ciclo + GANHO_FUNDO_VIRADA

            if saldo_atual >= alvo_virada:
                ciclo_atual += 1
                fundo_ciclo = saldo_atual
                alvo_virada = fundo_ciclo + GANHO_FUNDO_VIRADA
                novo_modo = "TENDÊNCIA" if (ciclo_atual % 2 == 1) else "REVERSÃO"
                print(f"[{datetime.now().strftime('%H:%M:%S')}] 🔄 VIRADA DE CICLO #{ciclo_atual} -> {novo_modo} | Novo Fundo: {fundo_ciclo:.2f}")

            if lucro_sessao >= STOP_WIN:
                print(f"[{datetime.now().strftime('%H:%M:%S')}] 🏆 STOP WIN BATIDO (+{STOP_WIN:.2f})! Encerrando.")
                break
            if lucro_sessao <= -abs(STOP_LOSS):
                print(f"[{datetime.now().strftime('%H:%M:%S')}] 🛑 STOP LOSS ATINGIDO (-{STOP_LOSS:.2f})! Encerrando.")
                break

            candles = api.get_realtime_candles(ATIVO, 60)
            if not candles or len(candles) < 3:
                time.sleep(0.15)
                continue

            timestamps = sorted(candles.keys())
            ts_atual = timestamps[-1]
            ts_anterior = timestamps[-2]

            close_anterior = float(candles[ts_anterior]["close"])
            preco_atual = float(candles[ts_atual]["close"])

            ts_bruto = int(api.get_server_timestamp())
            if ts_bruto > 10000000000:
                ts_bruto = ts_bruto // 1000
            segundo_vela = ts_bruto % 60

            dentro_janela = SEGUNDO_MIN_ENTRADA <= segundo_vela <= SEGUNDO_MAX_ENTRADA
            candle_livre = (id_candle_operado != ts_atual)
            modo_tendencia = (ciclo_atual % 2 == 1)
            modo_lbl = "TENDENCIA" if modo_tendencia else "REVERSAO"

            if dentro_janela and candle_livre:
                direcao = None
                if not modo_tendencia:
                    if preco_atual > close_anterior:
                        direcao = "put"
                    elif preco_atual < close_anterior:
                        direcao = "call"
                else:
                    if preco_atual > close_anterior:
                        direcao = "call"
                    elif preco_atual < close_anterior:
                        direcao = "put"

                if direcao is not None:
                    status_ordem, id_ordem, modalidade = enviar_ordem_hibrida(
                        api, VALOR_ENTRADA, ATIVO, direcao, EXPIRACAO_MIN
                    )
                    if status_ordem:
                        id_candle_operado = ts_atual
                        lucro_op = aguardar_resultado(api, id_ordem, modalidade)
                        lucro_sessao += lucro_op
                        saldo_atual = float(api.get_balance())

                        if lucro_op > 0:
                            wins += 1
                            res_txt = "WIN"
                        elif lucro_op < 0:
                            losses += 1
                            if saldo_atual < fundo_ciclo:
                                fundo_ciclo = saldo_atual
                            res_txt = "LOSS"
                        else:
                            empates += 1
                            res_txt = "EMPATE"

                        print(
                            f"[{datetime.now().strftime('%H:%M:%S')}] [C{ciclo_atual}-{modo_lbl}] {direcao.upper()} -> {res_txt} ({lucro_op:+.2f}) | "
                            f"Saldo:{saldo_atual:.2f} | Fundo:{fundo_ciclo:.2f} | Placar:{wins}W-{losses}L"
                        )
                        registrar_csv(
                            ciclo_atual, modo_lbl, ATIVO, modalidade, direcao, segundo_vela,
                            close_anterior, preco_atual, id_ordem, res_txt, lucro_op, fundo_ciclo, saldo_atual, lucro_sessao
                        )
                    else:
                        id_candle_operado = ts_atual

            time.sleep(0.1)

        except KeyboardInterrupt:
            print("\n⏹️ Encerrado manualmente.")
            break
        except Exception as e:
            print(f"[{datetime.now().strftime('%H:%M:%S')}] ⚠️ Erro: {e}. Retomando em 2s...")
            time.sleep(2)

    api.stop_candles_stream(ATIVO, 60)

if __name__ == "__main__":
    iniciar_robo()  
