//+------------------------------------------------------------------+
//|                                 Rompimento_Close_CorteCorpo70.mq5|
//|                        QG-Python / Bancada Quantitativa MQL5     |
//+------------------------------------------------------------------+
#property copyright "QG-Python"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

// ==================================================================
// ⚙️ PAINEL DE PARÂMETROS (CORTE POR CORPO CONTRÁRIO > 70% ANTERIOR)
// ==================================================================
input double InpLote                = 0.01;     // Volume fixo (Lote)
input int    InpBufferPontos        = 15;       // Pontos além do Close anterior para disparar entrada
input int    InpMaxPercentualTempo  = 35;       // "No começo da vela": entra só nos primeiros 35% do tempo
input double InpPercCorpoCorte      = 70.0;     // Encerra se o corpo contrário passar de X% do corpo anterior
input int    InpMinCorpoAnteriorPts = 30;       // Ignora se a vela anterior foi um Doji minúsculo (pontos)
input int    InpMaxSpreadPontos     = 50;       // Spread máximo permitido (50 p/ XAUUSD/EURUSD | 2500 p/ BTCUSD)
input int    InpMagicNumber         = 20261229; // Identificador exclusivo do robô

// Variáveis globais de controle
datetime ultimaVelaOperada = 0;
datetime velaAbertaPosicao = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(15);
   Print("✅ Rompimento_Close_CorteCorpo70 iniciado! Magic: ", InpMagicNumber);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Verifica posição aberta pelo robô e retorna ticket e tipo        |
//+------------------------------------------------------------------+
bool ExistePosicaoAberta(ulong &ticketPosicao, long &tipoPosicao)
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
            tipoPosicao   = PositionGetInteger(POSITION_TYPE);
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
   datetime tempoVelaAtual = iTime(_Symbol, _Period, 0);
   double   openAtual      = iOpen(_Symbol, _Period, 0);
   double   openAnterior   = iOpen(_Symbol, _Period, 1);
   double   closeAnterior  = iClose(_Symbol, _Period, 1);
   double   corpoAnterior  = MathAbs(closeAnterior - openAnterior);

   double   ask            = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double   bid            = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double   point          = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   // 1. GERENCIAMENTO DA POSIÇÃO ABERTA
   ulong ticket = 0;
   long  tipoPos = -1;
   if(ExistePosicaoAberta(ticket, tipoPos))
   {
      // A) Se a vela fechou e virou para o próximo candle -> ENCERRA NORMALMENTE
      if(tempoVelaAtual != velaAbertaPosicao)
      {
         if(trade.PositionClose(ticket))
            Print("⏱️ Jogada encerrada no fechamento do candle.");
         return;
      }

      // B) Se ainda está na mesma vela, checa se o corpo contrário cresceu > 70% do corpo anterior
      double limiteCorpoCorte = corpoAnterior * (InpPercCorpoCorte / 100.0);

      if(tipoPos == POSITION_TYPE_BUY)
      {
         // Está COMPRADO -> verifica tamanho do corpo vermelho atual (OpenAtual - Bid)
         double corpoVermelhoAtual = openAtual - bid;
         if(corpoVermelhoAtual > limiteCorpoCorte)
         {
            if(trade.PositionClose(ticket))
               Print("🛑 CORTE DE DEFESA (Compra): Corpo vermelho (", DoubleToString(corpoVermelhoAtual/point, 0),
                     " pts) passou de ", InpPercCorpoCorte, "% do corpo anterior!");
            return;
         }
      }
      else if(tipoPos == POSITION_TYPE_SELL)
      {
         // Está VENDIDO -> verifica tamanho do corpo verde atual (Ask - OpenAtual)
         double corpoVerdeAtual = ask - openAtual;
         if(corpoVerdeAtual > limiteCorpoCorte)
         {
            if(trade.PositionClose(ticket))
               Print("🛑 CORTE DE DEFESA (Venda): Corpo verde (", DoubleToString(corpoVerdeAtual/point, 0),
                     " pts) passou de ", InpPercCorpoCorte, "% do corpo anterior!");
            return;
         }
      }

      return; // Mantém a posição aberta enquanto não bater nos 70% nem fechar o candle
   }

   // 2. TRAVA DE 1 JOGADA POR CANDLE
   if(tempoVelaAtual == ultimaVelaOperada)
      return;

   // 3. GARANTE QUE ESTÁ NO COMEÇO DA VELA (primeiros 35% do tempo)
   int duracaoVelaSeg = PeriodSeconds(_Period);
   int segDecorridos  = (int)(TimeCurrent() - tempoVelaAtual);
   double percTempo   = (duracaoVelaSeg > 0) ? ((double)segDecorridos / duracaoVelaSeg) * 100.0 : 100.0;

   if(percTempo > InpMaxPercentualTempo)
      return;

   // 4. FILTRO DE SPREAD E TAMANHO MÍNIMO DO CORPO ANTERIOR
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPontos)
      return;

   if((corpoAnterior / point) < InpMinCorpoAnteriorPts)
      return; // Evita entrar se a vela anterior não teve corpo relevante

   // 5. GATILHO NO COMEÇO DA VELA: SUBIU ACIMA DO CLOSE -> COMPRA | DESCEU ABAIXO -> VENDA
   double bufferDist = InpBufferPontos * point;

   if(ask > (closeAnterior + bufferDist))
   {
      if(trade.Buy(InpLote, _Symbol, ask, 0.0, 0.0, "Compra Inicio + Corte70"))
      {
         ultimaVelaOperada = tempoVelaAtual;
         velaAbertaPosicao = tempoVelaAtual;
         Print("📈 COMPRA aberta no começo da vela! Ask: ", ask);
      }
   }
   else if(bid < (closeAnterior - bufferDist))
   {
      if(trade.Sell(InpLote, _Symbol, bid, 0.0, 0.0, "Venda Inicio + Corte70"))
      {
         ultimaVelaOperada = tempoVelaAtual;
         velaAbertaPosicao = tempoVelaAtual;
         Print("📉 VENDA aberta no começo da vela! Bid: ", bid);
      }
   }
}
//+------------------------------------------------------------------+
   
