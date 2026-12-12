//+------------------------------------------------------------------+
//|                                      Sniper_2Decimos_3Candles.mq5|
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// PARÂMETROS CONFIGURÁVEIS (2/10 DO CANDLE + STOP EXTREMOS + 3 CANDLES)
//====================================================================
input ulong  InpMagicNumber     = 20261212; // Identificador único (mude se abrir 2 gráficos)
input double InpLotSize         = 0.01;     // Lote fixo por operação
input int    InpCandlesDuracao  = 3;        // Encerra automaticamente ao completar X candles (3)
input int    InpMinCandlePts    = 50;       // Tamanho mínimo do candle anterior em pontos (evita vela parada)
input int    InpMaxSpread       = 2500;     // Spread máximo permitido em pontos
input bool   InpBloquearFDS     = true;     // Bloquear Sábado e Domingo
input int    InpHoraInicioSeg   = 14;       // Hora liberação Segunda (Servidor)
input int    InpHoraFimSex      = 22;       // Hora bloqueio Sexta (Servidor)

datetime ultima_vela_operada = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit()
  {
   trade.SetExpertMagicNumber(InpMagicNumber);
   ultima_vela_operada = 0;
   Print("🔌 [QG-MQL5] Sniper 2/10 com Stop nos Extremos e Saída no 3º Candle Ativado!");
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Execução a cada Tique                                            |
//+------------------------------------------------------------------+
void OnTick()
  {
   // 1. Auditoria de tempo: encerra ordens que atingiram o 3º candle
   GerenciarTempoOrdens();

   // 2. Filtros de horário e spread
   if(!HorarioPermitido()) return;
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpread) return;

   datetime vela_atual = iTime(_Symbol, PERIOD_CURRENT, 0);

   // 3. Trava de no máximo 1 operação por candle
   if(vela_atual == ultima_vela_operada)
     {
      AtualizarPainel(0, 0, 0, 0);
      return;
     }

   // 4. Medição do Candle Anterior Fechado (Barra 1) dividido em 10 partes
   double maxima_ant = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double minima_ant = iLow(_Symbol, PERIOD_CURRENT, 1);
   double amplitude  = maxima_ant - minima_ant;

   if(amplitude < (InpMinCandlePts * _Point) || amplitude <= 0)
     {
      AtualizarPainel(maxima_ant, minima_ant, 0, 0);
      return;
     }

   double dois_decimos   = (amplitude / 10.0) * 2.0;
   double gatilho_compra = NormalizeDouble(maxima_ant - dois_decimos, _Digits);
   double gatilho_venda  = NormalizeDouble(minima_ant + dois_decimos, _Digits);

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   // 5. Gatilho de Compra: 2/10 abaixo da máxima -> Stop Loss na Mínima
   if(ask >= gatilho_compra)
     {
      double sl_compra = NormalizeDouble(minima_ant, _Digits);
      if(trade.Buy(InpLotSize, _Symbol, ask, sl_compra, 0, "Compra 2/10 Max"))
        {
         ultima_vela_operada = vela_atual;
         Print("🟢 [COMPRA 2/10] Entrada: ", ask, " | SL na Mínima: ", sl_compra);
        }
     }
   // 6. Gatilho de Venda: 2/10 acima da mínima -> Stop Loss na Máxima
   else if(bid <= gatilho_venda)
     {
      double sl_venda = NormalizeDouble(maxima_ant, _Digits);
      if(trade.Sell(InpLotSize, _Symbol, bid, sl_venda, 0, "Venda 2/10 Min"))
        {
         ultima_vela_operada = vela_atual;
         Print("🔴 [VENDA 2/10] Entrada: ", bid, " | SL na Máxima: ", sl_venda);
        }
     }

   AtualizarPainel(maxima_ant, minima_ant, gatilho_compra, gatilho_venda);
  }

//+------------------------------------------------------------------+
//| Encerra cada ordem quando completar 3 candles desde a abertura   |
//+------------------------------------------------------------------+
void GerenciarTempoOrdens()
  {
   datetime tempo_barra_atual = iTime(_Symbol, PERIOD_CURRENT, 0);
   int seg_por_barra = PeriodSeconds(PERIOD_CURRENT);
   if(seg_por_barra <= 0) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
        {
         ulong ticket = PositionGetInteger(POSITION_TICKET);
         datetime tempo_abertura = (datetime)PositionGetInteger(POSITION_TIME);
         
         // Calcula em qual barra a ordem foi aberta e quantos candles já passaram
         datetime barra_abertura = tempo_abertura - (tempo_abertura % seg_por_barra);
         int candles_passados = (int)((tempo_barra_atual - barra_abertura) / seg_por_barra);

         if(candles_passados >= InpCandlesDuracao)
           {
            if(trade.PositionClose(ticket))
               Print("⏱️ [3º CANDLE ATINGIDO] Ordem #", ticket, " encerrada após ", candles_passados, " candles.");
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Filtro de Horário                                                |
//+------------------------------------------------------------------+
bool HorarioPermitido()
  {
   MqlDateTime t;
   TimeCurrent(t);

   if(InpBloquearFDS && (t.day_of_week == 0 || t.day_of_week == 6)) return false;
   if(t.day_of_week == 1 && t.hour < InpHoraInicioSeg) return false;
   if(t.day_of_week == 5 && t.hour >= InpHoraFimSex) return false;

   return true;
  }

//+------------------------------------------------------------------+
//| Painel Informativo no Gráfico                                    |
//+------------------------------------------------------------------+
void AtualizarPainel(double max_a, double min_a, double g_buy, double g_sell)
  {
   int abertas = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         abertas++;

   Comment("🟢 [SNIPER 2/10 - STOP EXTREMOS - SAÍDA 3º CANDLE]\n",
           "Ativo: ", _Symbol, " | Lote: ", InpLotSize, " | Ordens Abertas: ", abertas, "\n",
           "Gatilho Compra (2/10 Max): ", DoubleToString(g_buy, _Digits), " (SL: ", DoubleToString(min_a, _Digits), ")\n",
           "Gatilho Venda  (2/10 Min): ", DoubleToString(g_sell, _Digits), " (SL: ", DoubleToString(max_a, _Digits), ")");
  }
//+------------------------------------------------------------------+
