//+------------------------------------------------------------------+
//|                                  XAUUSD_M10_Corpo250_EMA_RSI.mq5 |
//|                        QG-Python / Bancada Quantitativa MQL5     |
//+------------------------------------------------------------------+
#property copyright "QG-Python"
#property version   "1.10"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

// ==================================================================
// ⚙️ PAINEL DE PARÂMETROS (CONFIGURAÇÃO VENCEDORA XAUUSD M10)
// ==================================================================
input group "=== Gerenciamento e Proteção de Banca ==="
input double InpLote              = 0.01;      // Volume fixo (Lote)
input int    InpStopLossPts       = 500;       // Stop Loss calibrado (500 pts = US$ 5,00)
input int    InpTakeProfitPts     = 0;         // Take Profit fixo (0 = encerra no fechamento da vela M10)
input int    InpMaxSpreadPontos   = 25;        // Spread máximo permitido no Ouro ECN (pontos)
input int    InpMagicNumber       = 20261233;  // Identificador exclusivo do robô

input group "=== Filtros da Estratégia Vencedora (M10) ==="
input int    InpMinCorpoPts       = 250;       // Corpo mínimo da vela M10 anterior (pontos)
input int    InpBufferRompPts     = 20;        // Pontos acima do Close anterior para disparar Compra
input int    InpMaxMinutosEntrada = 3;         // Janela inicial da vela M10 (primeiros 3 minutos)
input int    InpPeriodoEMA        = 20;        // Período da EMA de tendência
input int    InpPeriodoRSI        = 14;        // Período do RSI
input double InpRSIMin            = 55.0;      // RSI mínimo de força compradora
input double InpRSIMax            = 70.0;      // RSI máximo (evita topo esticado)

// Handles e controle
int      handleEMA = INVALID_HANDLE;
int      handleRSI = INVALID_HANDLE;
datetime ultimaVelaOperada = 0;
datetime velaAbertaPosicao = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(15);

   handleEMA = iMA(_Symbol, PERIOD_M10, InpPeriodoEMA, 0, MODE_EMA, PRICE_CLOSE);
   handleRSI = iRSI(_Symbol, PERIOD_M10, InpPeriodoRSI, PRICE_CLOSE);

   if(handleEMA == INVALID_HANDLE || handleRSI == INVALID_HANDLE)
   {
      Print("❌ Erro ao carregar indicadores EMA ou RSI em M10.");
      return(INIT_FAILED);
   }

   Print("✅ XAUUSD_M10_Corpo250_EMA_RSI iniciado! SL: ", InpStopLossPts, " pts | Magic: ", InpMagicNumber);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Finalização                                                      |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(handleEMA != INVALID_HANDLE) IndicatorRelease(handleEMA);
   if(handleRSI != INVALID_HANDLE) IndicatorRelease(handleRSI);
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
   datetime tempoVelaM10 = iTime(_Symbol, PERIOD_M10, 0);
   if(tempoVelaM10 == 0) return;

   // 1. Encerra a operação automaticamente assim que a vela M10 fecha
   ulong ticket = 0;
   if(ExistePosicaoAberta(ticket))
   {
      if(tempoVelaM10 != velaAbertaPosicao)
      {
         if(trade.PositionClose(ticket))
            Print("⏱️ Compra encerrada no fechamento da vela M10.");
      }
      return;
   }

   // 2. Trava rígida: máximo 1 operação por vela M10
   if(tempoVelaM10 == ultimaVelaOperada)
      return;

   // 3. Janela inicial: entra apenas nos primeiros 3 minutos (180s) da vela M10
   int segDecorridos = (int)(TimeCurrent() - tempoVelaM10);
   if(segDecorridos > (InpMaxMinutosEntrada * 60))
      return;

   // 4. Filtro de Spread máximo
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPontos)
      return;

   // 5. Dados da vela M10 anterior fechada (índice 1)
   double openAnt  = iOpen(_Symbol, PERIOD_M10, 1);
   double closeAnt = iClose(_Symbol, PERIOD_M10, 1);
   double point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   double corpoAntPts = (closeAnt - openAnt) / point;
   if(corpoAntPts < InpMinCorpoPts)
      return; // Exige vela anterior verde >= 250 pontos

   // 6. Indicadores EMA 20 e RSI 14 fechados (índices 1 e 2)
   double ema[], rsi[];
   ArraySetAsSeries(ema, true);
   ArraySetAsSeries(rsi, true);

   if(CopyBuffer(handleEMA, 0, 0, 4, ema) < 4) return;
   if(CopyBuffer(handleRSI, 0, 0, 4, rsi) < 4) return;

   bool condEMA = (closeAnt > ema[1]) && (ema[1] > ema[2]);
   bool condRSI = (rsi[1] >= InpRSIMin) && (rsi[1] <= InpRSIMax);

   if(!condEMA || !condRSI)
      return;

   // 7. Gatilho: Ask ultrapassou Close anterior + Buffer de 20 pontos
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double nivelCompra = closeAnt + (InpBufferRompPts * point);

   if(ask >= nivelCompra)
   {
      double sl = (InpStopLossPts > 0)   ? NormalizeDouble(ask - InpStopLossPts * point, _Digits)   : 0.0;
      double tp = (InpTakeProfitPts > 0) ? NormalizeDouble(ask + InpTakeProfitPts * point, _Digits) : 0.0;

      if(trade.Buy(InpLote, _Symbol, ask, sl, tp, "M10 Corpo250 EMA+RSI"))
      {
         ultimaVelaOperada = tempoVelaM10;
         velaAbertaPosicao = tempoVelaM10;
         Print("📈 COMPRA M10 aberta! Ask:", ask, " | CorpoAnt:", DoubleToString(corpoAntPts, 0), " pts | RSI:", DoubleToString(rsi[1], 1));
      }
   }
}
//+------------------------------------------------------------------+
