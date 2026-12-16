

//+------------------------------------------------------------------+
//|                               Sniper_Extremos_Invertido_V130.mq5 |
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "1.30"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// PARÂMETROS CONFIGURÁVEIS (VENDE NA MÁXIMA / COMPRA NA MÍNIMA)
//====================================================================
input ulong  InpMagicNumber     = 20261215; // Identificador único
input double InpLotSize         = 0.01;     // Lote fixo por operação
input int    InpCandlesDuracao  = 3;        // Encerra automaticamente ao completar X candles (3)
input double InpFatorStopExt    = 0.50;     // Stop Loss além da máxima/mínima (0.50 = 50% do tamanho da vela)
input int    InpMinCandlePts    = 10000;    // Tamanho mínimo do candle anterior em pontos
input int    InpMaxSpread       = 2500;     // Spread máximo permitido em pontos
input double InpMaxPerdaDiaUSD  = 10.00;    // Disjuntor diário de perda máxima (US$)
input bool   InpBloquearFDS     = false;    // Bloquear Sábado e Domingo

datetime ultima_vela_operada = 0;
datetime ultima_tentativa    = 0;
int      dia_controle        = -1;
double   saldo_inicio_dia    = 0.0;

int OnInit()
  {
   trade.SetExpertMagicNumber(InpMagicNumber);
   dia_controle     = -1;
   saldo_inicio_dia = AccountInfoDouble(ACCOUNT_EQUITY);
   return(INIT_SUCCEEDED);
  }

void OnTick()
  {
   MqlDateTime t;
   TimeCurrent(t);

   if(t.day_of_year != dia_controle)
     {
      dia_controle     = t.day_of_year;
      saldo_inicio_dia = AccountInfoDouble(ACCOUNT_EQUITY);
     }

   GerenciarTempoOrdens();

   // Disjuntor de segurança diário
   double resultado_dia = AccountInfoDouble(ACCOUNT_EQUITY) - saldo_inicio_dia;
   if(resultado_dia <= -MathAbs(InpMaxPerdaDiaUSD))
     {
      FecharTudo();
      Comment("🛑 [DISJUNTOR DIÁRIO ATIVADO] Perda máxima de US$ ", InpMaxPerdaDiaUSD, " atingida hoje.");
      return;
     }

   if(InpBloquearFDS && (t.day_of_week == 0 || t.day_of_week == 6)) return;
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpread) return;

   datetime vela_atual = iTime(_Symbol, PERIOD_CURRENT, 0);
   if(vela_atual == ultima_vela_operada || (TimeCurrent() - ultima_tentativa) < 30) return;

   double maxima_ant = iHigh(_Symbol, PERIOD_CURRENT, 1);
   double minima_ant = iLow(_Symbol, PERIOD_CURRENT, 1);
   double amplitude  = maxima_ant - minima_ant;

   if(amplitude < (InpMinCandlePts * _Point) || amplitude <= 0) return;

   double folga_stop = amplitude * InpFatorStopExt;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   // 1. Tocou exatamente na MÁXIMA anterior -> VENDE (Stop acima da máxima)
   if(bid >= maxima_ant)
     {
      ultima_tentativa = TimeCurrent();
      double sl_venda = NormalizeDouble(maxima_ant + folga_stop, _Digits);
      if(trade.Sell(InpLotSize, _Symbol, bid, sl_venda, 0, "Sell Exato Maxima"))
        {
         ultima_vela_operada = vela_atual;
         Print("🔴 [VENDA NA MÁXIMA] Entrada: ", bid, " | SL acima da Máx: ", sl_venda);
        }
     }
   // 2. Tocou exatamente na MÍNIMA anterior -> COMPRA (Stop abaixo da mínima)
   else if(bid <= minima_ant)
     {
      ultima_tentativa = TimeCurrent();
      double sl_compra = NormalizeDouble(minima_ant - folga_stop, _Digits);
      if(trade.Buy(InpLotSize, _Symbol, ask, sl_compra, 0, "Buy Exato Minima"))
        {
         ultima_vela_operada = vela_atual;
         Print("🟢 [COMPRA NA MÍNIMA] Entrada: ", ask, " | SL abaixo da Mín: ", sl_compra);
        }
     }
  }

void GerenciarTempoOrdens()
  {
   datetime tempo_barra_atual = iTime(_Symbol, PERIOD_CURRENT, 0);
   int seg_por_barra = PeriodSeconds(PERIOD_CURRENT);
   if(seg_por_barra <= 0) return;

   static datetime ultimo_fechamento = 0;
   if((TimeCurrent() - ultimo_fechamento) < 5) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
        {
         ulong ticket = PositionGetInteger(POSITION_TICKET);
         datetime tempo_abertura = (datetime)PositionGetInteger(POSITION_TIME);
         datetime barra_abertura = tempo_abertura - (tempo_abertura % seg_por_barra);
         if((int)((tempo_barra_atual - barra_abertura) / seg_por_barra) >= InpCandlesDuracao)
           {
            ultimo_fechamento = TimeCurrent();
            trade.PositionClose(ticket);
           }
        }
     }
  }

void FecharTudo()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         trade.PositionClose(PositionGetTicket(i));
  }
//+------------------------------------------------------------------+
