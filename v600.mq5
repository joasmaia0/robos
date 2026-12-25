//+------------------------------------------------------------------+
//|                             Rompimento_Close_CorteCorpo_Puro.mq5 |
//|                        QG-Python / Bancada Quantitativa MQL5     |
//+------------------------------------------------------------------+
#property copyright "QG-Python"
#property version   "1.20"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

// ==================================================================
// ⚙️ PAINEL DE PARÂMETROS (REGRA PURA: SEM BUFFER E SEM LIMITE TEMPO)
// ==================================================================
input double InpLote                = 0.01;     // Volume fixo (Lote)
input double InpPercCorpoCorte      = 40.0;     // Encerra se o corpo contrário passar de X% do corpo anterior
input int    InpMaxSpreadPontos     = 3000;     // Spread máximo permitido (3000 p/ BTCUSD | 60 p/ XAUUSD)
input int    InpMaxTentativasCandle = 2;        // Máximo de tentativas por candle em caso de recusa
input int    InpIntervaloErroSeg    = 15;       // Espera (segundos) após eventual recusa da corretora
input int    InpMagicNumber         = 20261230; // Identificador exclusivo do robô

// Variáveis globais de controle
datetime ultimaVelaOperada  = 0;
datetime velaAbertaPosicao  = 0;
datetime velaControleErro   = 0;
datetime ultimoErroTempo    = 0;
int      tentativasNaVela   = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(20);
   Print("✅ Rompimento_Close_CorteCorpo_Puro iniciado! Magic: ", InpMagicNumber);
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

   // Reseta contador de tentativas quando vira para um novo candle
   if(tempoVelaAtual != velaControleErro)
   {
      velaControleErro = tempoVelaAtual;
      tentativasNaVela = 0;
   }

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

      // B) Se ainda está na mesma vela, checa se o corpo contrário cresceu > X% do corpo anterior
      double limiteCorpoCorte = corpoAnterior * (InpPercCorpoCorte / 100.0);

      if(tipoPos == POSITION_TYPE_BUY)
      {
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
         double corpoVerdeAtual = ask - openAtual;
         if(corpoVerdeAtual > limiteCorpoCorte)
         {
            if(trade.PositionClose(ticket))
               Print("🛑 CORTE DE DEFESA (Venda): Corpo verde (", DoubleToString(corpoVerdeAtual/point, 0),
                     " pts) passou de ", InpPercCorpoCorte, "% do corpo anterior!");
            return;
         }
      }

      return; // Mantém a posição aberta enquanto não bater no corte nem fechar o candle
   }

   // 2. TRAVA DE 1 JOGADA POR CANDLE + PROTEÇÃO CONTRA RECUSA
   if(tempoVelaAtual == ultimaVelaOperada)
      return;

   if(tentativasNaVela >= InpMaxTentativasCandle)
      return;

   if((TimeCurrent() - ultimoErroTempo) < InpIntervaloErroSeg)
      return;

   // 3. FILTRO DE SPREAD MÁXIMO
   if(SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPontos)
      return;

   // 4. GATILHO PURO: SUBIU ACIMA DO CLOSE ANTERIOR -> COMPRA | DESCEU ABAIXO -> VENDA
   if(ask > closeAnterior)
   {
      if(trade.Buy(InpLote, _Symbol, ask, 0.0, 0.0, "Compra Puro + CorteCorpo"))
      {
         ultimaVelaOperada = tempoVelaAtual;
         velaAbertaPosicao = tempoVelaAtual;
         Print("📈 COMPRA aberta! Ask: ", ask, " > CloseAnt: ", closeAnterior);
      }
      else
      {
         tentativasNaVela++;
         ultimoErroTempo = TimeCurrent();
      }
   }
   else if(bid < closeAnterior)
   {
      if(trade.Sell(InpLote, _Symbol, bid, 0.0, 0.0, "Venda Puro + CorteCorpo"))
      {
         ultimaVelaOperada = tempoVelaAtual;
         velaAbertaPosicao = tempoVelaAtual;
         Print("📉 VENDA aberta! Bid: ", bid, " < CloseAnt: ", closeAnterior);
      }
      else
      {
         tentativasNaVela++;
         ultimoErroTempo = TimeCurrent();
      }
   }
}
//+------------------------------------------------------------------+
   
