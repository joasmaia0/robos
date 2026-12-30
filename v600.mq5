import time
import sys
import csv
import os
from datetime import datetime
from iqoptionapi.stable_api import IQ_Option
import iqoptionapi.global_value as global_value

# ==============================================================================
# ⚙️ PAINEL DE CONFIGURAÇÃO — VIRADA POR FUNDO DE SALDO (+R$ 11,00 DO FUNDO)
# ==============================================================================
SSID_NAVEGADOR = "90ce2f876c5b10f5f3619809502e75eu"  # Atualize com o cookie 'ssid' do navegador

TIPO_CONTA = "PRACTICE"            # Conta DEMO para testar ao vivo com segurança
ATIVO = "EURUSD-OTC"               # Par ativo agora
VALOR_ENTRADA = 2.00               # Mão fixa de R$ 2,00
EXPIRACAO_MIN = 1                  # Expira no fechamento da própria vela M1

GANHO_FUNDO_VIRADA = 11.00         # Ao subir +R$ 11,00 a partir do menor saldo do ciclo, inverte!
STOP_WIN = 55.00                   # Meta de lucro líquido na sessão (encerra o robô)
STOP_LOSS = 30.00                  # Limite máximo de perda líquida na sessão (encerra o robô)

# Janela de segundos da vela M1 (:01s a :28s garante expiração na própria vela atual)
SEGUNDO_MIN_ENTRADA = 1
SEGUNDO_MAX_ENTRADA = 28

ARQUIVO_LOG_CSV = "operacoes_fundo_saldo_11_m1.csv"

# ==============================================================================
# 🔌 CONEXÃO, LOGS E DISPARO HÍBRIDO (BINÁRIA -> DIGITAL V2)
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
    print(f"[{datetime.now().strftime('%H:%M:%S')}] Conectando à IQ Option via SSID...")
    api = IQ_Option("", "")
    global_value.SSID = SSID_NAVEGADOR
    api.connect()
    time.sleep(2)

    if not api.check_connect():
        print("❌ Falha na conexão. Atualize o cookie SSID no navegador e cole aqui.")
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
    print(f"⏳ Aguardando fechamento da vela M1 ({modalidade} | ID: {id_ordem})...")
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
                            win_amt = float(op.get("win_amount", 0))
                            return win_amt - VALOR_ENTRADA
                except Exception:
                    pass
                print("⚠️ Timeout de 75s atingido na consulta da Binária. Liberando loop...")
                return 0.0

            time.sleep(0.4)
    else:
        while True:
            check, valor = api.check_win_digital_v2(id_ordem)
            if check:
                return float(valor)
            if time.time() - inicio > 75:
                print("⚠️ Timeout de 75s atingido na Digital. Liberando loop...")
                return 0.0
            time.sleep(0.4)
            
# ==============================================================================
# 🚀 MOTOR PRINCIPAL — VIRADA AUTOMÁTICA QUANDO SOBE +R$ 11,00 DO MENOR SALDO
# ==============================================================================
def iniciar_robo():
    inicializar_csv()
    api, saldo_inicial = conectar()

    api.start_candles_stream(ATIVO, 60, 10)
    time.sleep(2)

    saldo_atual = saldo_inicial
    fundo_ciclo = saldo_inicial      # Acompanha o menor saldo atingido no ciclo (ex: 9988 -> 9976)
    lucro_sessao = 0.0

    wins, losses, empates = 0, 0, 0
    id_candle_operado = None
    ciclo_atual = 0                  # 0 = Reversão | 1 = Tendência | 2 = Reversão | 3 = Tendência...

    print(f"\n🔄 Monitorando {ATIVO} (M1) | Inverte sempre que o saldo subir +R$ {GANHO_FUNDO_VIRADA:.2f} a partir do fundo!")
    print(f"💰 Saldo Inicial: {saldo_inicial:.2f} | Alvo 1ª Virada: {fundo_ciclo + GANHO_FUNDO_VIRADA:.2f}")
    print("-" * 110)

    while True:
        try:
            verificar_conexao(api)

            # Atualiza o fundo se o saldo caiu abaixo da mínima atual do ciclo
            if saldo_atual < fundo_ciclo:
                fundo_ciclo = saldo_atual

            alvo_virada = fundo_ciclo + GANHO_FUNDO_VIRADA

            # Se o saldo subiu +R$ 11,00 a partir do fundo (ex: 9976 -> 9987), INVERTE e trava novo fundo!
            if saldo_atual >= alvo_virada:
                ciclo_atual += 1
                fundo_ciclo = saldo_atual
                alvo_virada = fundo_ciclo + GANHO_FUNDO_VIRADA
                novo_modo = "TENDÊNCIA (Subiu Compra)" if (ciclo_atual % 2 == 1) else "REVERSÃO (Subiu Vende)"
                print(
                    f"\n\n🔄✨ SALDO ATINGIU {saldo_atual:.2f} (+R$ {GANHO_FUNDO_VIRADA:.2f} acima do fundo)! "
                    f"Ciclo #{ciclo_atual} -> Agora em {novo_modo} | Novo Fundo: {fundo_ciclo:.2f} | Próx. Alvo: {alvo_virada:.2f}\n"
                )

            if lucro_sessao >= STOP_WIN:
                print(f"\n\n🏆 STOP WIN FINAL BATIDO (+{STOP_WIN:.2f})! Saldo: {saldo_atual:.2f} ({wins}W x {losses}L) — Robô encerrado!")
                break
            if lucro_sessao <= -abs(STOP_LOSS):
                print(f"\n\n🛑 STOP LOSS ATINGIDO (-{STOP_LOSS:.2f})! Saldo: {saldo_atual:.2f} ({wins}W x {losses}L) — Robô encerrado!")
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

            decisivos = wins + losses
            taxa = (wins / decisivos * 100) if decisivos > 0 else 0.0

            modo_tendencia = (ciclo_atual % 2 == 1)
            modo_lbl = "TENDENCIA" if modo_tendencia else "REVERSAO"

            sys.stdout.write(
                f"\r[:{segundo_vela:02d}s] [C{ciclo_atual}-{modo_lbl}] {ATIVO} | "
                f"Saldo:{saldo_atual:.2f} (Fundo:{fundo_ciclo:.2f} -> Alvo:{alvo_virada:.2f}) | "
                f"Placar:{wins}W-{losses}L ({taxa:.1f}%)   "
            )
            sys.stdout.flush()

            if dentro_janela and candle_livre:
                direcao = None

                if not modo_tendencia:
                    if preco_atual > close_anterior:
                        direcao = "put"
                        seta = f"📉 VENDA (C{ciclo_atual}-REVERSÃO)"
                    elif preco_atual < close_anterior:
                        direcao = "call"
                        seta = f"📈 COMPRA (C{ciclo_atual}-REVERSÃO)"
                else:
                    if preco_atual > close_anterior:
                        direcao = "call"
                        seta = f"📈 COMPRA (C{ciclo_atual}-TENDÊNCIA)"
                    elif preco_atual < close_anterior:
                        direcao = "put"
                        seta = f"📉 VENDA (C{ciclo_atual}-TENDÊNCIA)"

                if direcao is not None:
                    print(f"\n\n⚡ GATILHO {seta}! Atual:{preco_atual:.5f} vs CloseAnt:{close_anterior:.5f}")
                    status_ordem, id_ordem, modalidade = enviar_ordem_hibrida(
                        api, VALOR_ENTRADA, ATIVO, direcao, EXPIRACAO_MIN
                    )

                    if status_ordem:
                        id_candle_operado = ts_atual
                        print(f"✅ Ordem {modalidade} {direcao.upper()} aberta (ID: {id_ordem}) | Valor: {VALOR_ENTRADA:.2f}")
                        lucro_op = aguardar_resultado(api, id_ordem, modalidade)

                        lucro_sessao += lucro_op
                        saldo_atual = float(api.get_balance())

                        if lucro_op > 0:
                            wins += 1
                            res_txt = "WIN"
                            print(f"🟢 WIN! +{lucro_op:.2f} | Saldo: {saldo_atual:.2f} | Fundo: {fundo_ciclo:.2f} | Alvo Virada: {fundo_ciclo + GANHO_FUNDO_VIRADA:.2f}\n")
                        elif lucro_op < 0:
                            losses += 1
                            if saldo_atual < fundo_ciclo:
                                fundo_ciclo = saldo_atual
                            res_txt = "LOSS"
                            print(f"🔴 LOSS! {lucro_op:.2f} | Saldo: {saldo_atual:.2f} | Novo Fundo: {fundo_ciclo:.2f} | Alvo Virada: {fundo_ciclo + GANHO_FUNDO_VIRADA:.2f}\n")
                        else:
                            empates += 1
                            res_txt = "EMPATE"
                            print(f"⚪ EMPATE! 0.00 | Saldo: {saldo_atual:.2f}\n")

                        registrar_csv(
                            ciclo_atual, modo_lbl, ATIVO, modalidade, direcao, segundo_vela,
                            close_anterior, preco_atual, id_ordem, res_txt, lucro_op, fundo_ciclo, saldo_atual, lucro_sessao
                        )
                    else:
                        print(f"⚠️ Entrada ignorada -> {id_ordem}\n")
                        id_candle_operado = ts_atual

            time.sleep(0.1)

        except KeyboardInterrupt:
            print("\n\n⏹️ Robô encerrado manualmente pelo operador.")
            break
        except Exception as e:
            print(f"\n⚠️ Erro no loop: {e}. Retomando em 2s...")
            time.sleep(2)

    api.stop_candles_stream(ATIVO, 60)

if __name__ == "__main__":
    iniciar_robo()            


