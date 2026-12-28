//+------------------------------------------------------------------+
//|                             XAUUSD_H1_Venda_Close_Stop60Corpo.mq5|
//|                        QG-Python / Bancada Quantitativa MQL5     |
//+------------------------------------------------------------------+
#property copyright "QG-Python"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

// ==================================================================
// ⚙️ PAINEL DE PARÂMETROS (XAUUSD H1 | SUBIU > CLOSE -> VENDA | SL 60%)
// ==================================================================
input group "=== Gerenciamento e Proteção de Banca ==="
input double InpLote                = 0.01;      // Volume fixo (Lote)
input double InpPercStopCorpo       = 60.0;      // Stop Loss = X% do corpo da vela H1 anterior
input int    InpMaxStopLossPts      = 0;         // Teto máximo de SL em pontos (0 = usa só 60% | ex: 600)
input int    InpMinCorpoAntPts      = 50;        // Ignora se o corpo da vela H1 anterior for < 50 pts
input int    InpMaxSpreadPontos     = 30;        // Spread máximo permitido no Ouro ECN (pontos)
input int    InpMagicNumber         = 20261235;  // Identificador exclusivo do robô

input group "=== Janela de Entrada e Segurança ==="
input int    InpMaxMinutosEntrada   = 20;        // Entra apenas nos primeiros 20 minutos da hora H1
input int    InpMaxTentativasHora   = 2;         // Máximo de tentativas na mesma hora se houver recusa
input int    InpIntervaloErroSeg    = 15;        // Espera (segundos) após eventual falha de envio

// Variáveis globais de controle
datetime ultimaHoraOperada  = 0;
datetime horaAbertaPosicao  = 0;
datetime horaControleErro   = 0;
datetime ultimoErroTempo    = 0;
int      tentativasNaHora   = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(15);
   Print("✅ XAUUSD_H1_Venda_Close_Stop60Corpo iniciado! Stop: ", InpPercStopCorpo, "% corpo ant | Magic: ", InpMagicNumber);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Verifica se há posição aberta pelo robô                          |
//+------------------------------------------------------------------+
bool ExistePosicaoAberta(ulong &ticketPosicao)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
      {
         if(PositionGetString(POSITION_SYMBOL) == _Symbol &&
            PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         {
            ticketPosicao = ticket;
            return(true);
         }
      }
   }
   return(false);
}

//+------------------------------------------------------------------+
//| Loop Principal (Tick a Tick)                                     |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime tempoHoraAtual = iTime(_Symbol, PERIOD_H1, 0);
   if(tempoHoraAtual == 0) return;

   // Reseta contador de tentativas quando vira para nova hora H1
   if(tempoHoraAtual != horaControleErro)
   {
      horaControleErro = tempoHoraAtual;
      tentativasNaHora = 0;
   }

   // 1. Se virou para a próxima hora H1 -> encerra a venda automaticamente
   ulong ticket = 0;
   if(ExistePosicaoAberta(ticket))
   {
      if(tempoHoraAtual != horaAbertaPosicao)
      {
         if(trade.PositionClose(ticket))
            Print("⏱️ Venda H1 encerrada no fechamento do candle.");
      }
      return;
   }

   // 2. Trava rígida: no máximo 1 venda por hora H1 + blindagem contra recusa
   if(tempoHoraAtual == ultimaHoraOperada)
      return;

   if(tentativasNaHora >= InpMaxTentativasHora)
      return;

   if((TimeCurrent() - ultimoErroTempo) < InpIntervaloErroSeg)
      return;

   // 3. Janela inicial: apenas nos primeiros 20 minutos da hora H1
   int segDecorridos = (int)(TimeCurrent() - tempoHoraAtual);
   if(segDecorridos > (InpMaxMinutosEntrada * 60))
      return;

   // 4. Filtro de Spread máximo
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPontos)
      return;

   // 5. Calcula o tamanho do corpo da vela H1 anterior (índice 1)
   double openAnt  = iOpen(_Symbol, PERIOD_H1, 1);
   double closeAnt = iClose(_Symbol, PERIOD_H1, 1);
   double point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   double corpoAnt    = MathAbs(closeAnt - openAnt);
   double corpoAntPts = corpoAnt / point;

   if(corpoAntPts < InpMinCorpoAntPts)
      return;

   // 6. Gatilho: no início da hora H1, preço subiu acima do Close anterior -> VENDA (Sell)
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(ask > closeAnt)
   {
      double distStop = corpoAnt * (InpPercStopCorpo / 100.0);
      if(InpMaxStopLossPts > 0 && distStop > (InpMaxStopLossPts * point))
         distStop = InpMaxStopLossPts * point;

      // Garante distância mínima exigida pela corretora (Stops Level)
      long stopLevelPts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
      if(distStop < (stopLevelPts + 10) * point)
         distStop = (stopLevelPts + 10) * point;

      double sl = NormalizeDouble(bid + distStop, _Digits);

      if(trade.Sell(InpLote, _Symbol, bid, sl, 0.0, "H1 Close Venda + SL60Corpo"))
      {
         ultimaHoraOperada = tempoHoraAtual;
         horaAbertaPosicao = tempoHoraAtual;
         Print("📉 VENDA H1 aberta! Bid:", bid, " > CloseAnt:", closeAnt,
               " | SL:", sl, " (", DoubleToString(distStop/point, 0), " pts)");
      }
      else
      {
         tentativasNaHora++;
         ultimoErroTempo = TimeCurrent();
         Print("⚠️ Recusa na Venda H1 (Tentativa ", tentativasNaHora, "/", InpMaxTentativasHora, "). Código: ", trade.ResultRetcode());
      }
   }
}
//+------------------------------------------------------------------+
