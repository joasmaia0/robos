//+------------------------------------------------------------------+
//|                                Hedge_Colheita_300_EsperaVoltar.mq5|
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// PAINEL CONFIGURÁVEL (ABRE HEDGE -> COLHE +300 PTS -> ESPERA VOLTAR)
//====================================================================
input double InpLotSize           = 0.02;  // Lote fixo em cada ponta do Hedge
input int    InpAlvoColheitaPts   = 300;   // Pontos para fechar o vencedor e esperar voltar (300)
input double InpLucroLiquidoCiclo = 1.00;  // Fecha a perna restante assim que o ciclo der esse lucro líquido (US$)
input double InpStopMaxCicloUSD   = 30.00; // Stop Loss máximo de emergência do ciclo (US$)
input bool   InpBloquearFDS       = true;  // Bloquear Sábado e Domingo
input int    InpHoraInicioSegunda = 15;    // Início Segunda (15h MT5 = 10h00 Brasil)
input int    InpHoraFimSexta      = 22;    // Bloqueio Sexta (22h MT5 = 17h00 Brasil)

ulong  magic = 20261206;
double lucro_ja_colhido = 0.0;
bool   ja_colheu_vencedor = false;

int OnInit()
  {
   trade.SetExpertMagicNumber(magic);
   ResetarCiclo();
   Print("🔌 [QG-MQL5] Hedge Colheita 300pts + Espera Voltar Ativado!");
   return(INIT_SUCCEEDED);
  }

void ResetarCiclo()
  {
   lucro_ja_colhido   = 0.0;
   ja_colheu_vencedor = false;
  }

void OnTick()
  {
   MqlDateTime t;
   TimeCurrent(t);

   // Encerramento forçado na Sexta-feira à noite
   if(t.day_of_week == 5 && t.hour >= InpHoraFimSexta)
     {
      FecharTudo();
      ResetarCiclo();
      Comment("⏸️ [PAUSA SEXTA À NOITE]\nCiclo encerrado para o fim de semana.");
      return;
     }

   // Bloqueio de Fim de Semana e Segunda até as 10h00 Brasil (15h00 Servidor)
   if((InpBloquearFDS && (t.day_of_week == 0 || t.day_of_week == 6)) ||
      (t.day_of_week == 1 && t.hour < InpHoraInicioSegunda))
     {
      Comment("⏸️ [AGUARDANDO ABERTURA SEGUNDA]\nPregão liberado segunda a partir das 10h00 Brasil.");
      return;
     }

   // Varre as posições abertas do ciclo
   ulong ticket_buy = 0, ticket_sell = 0;
   double open_buy = 0, open_sell = 0;
   double flutuante_aberto = 0.0;
   int total_vivas = 0;

   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == magic)
        {
         total_vivas++;
         flutuante_aberto += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
         if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
           {
            ticket_buy = PositionGetInteger(POSITION_TICKET);
            open_buy   = PositionGetDouble(POSITION_PRICE_OPEN);
           }
         else
           {
            ticket_sell = PositionGetInteger(POSITION_TICKET);
            open_sell   = PositionGetDouble(POSITION_PRICE_OPEN);
           }
        }
     }

   double saldo_ciclo = lucro_ja_colhido + flutuante_aberto;

   //====================================================================
   // ETAPA 0: PROTEÇÃO DE EMERGÊNCIA (STOP LOSS MÁXIMO DO CICLO)
   //====================================================================
   if(total_vivas > 0 && saldo_ciclo <= -MathAbs(InpStopMaxCicloUSD))
     {
      Print("🛑 [STOP EMERGÊNCIA] Ciclo atingiu perda máxima de US$ ", DoubleToString(saldo_ciclo, 2));
      FecharTudo();
      ResetarCiclo();
      return;
     }

   //====================================================================
   // ETAPA 1: JÁ COLHEU OS +300 PTS E ESPEROU VOLTAR -> FECHA TUDO NO LUCRO!
   //====================================================================
   if(ja_colheu_vencedor && total_vivas > 0 && saldo_ciclo >= InpLucroLiquidoCiclo)
     {
      Print("💰 [RETORNO CONCLUÍDO!] Colheu +300 pts e esperou voltar! Lucro Líquido: US$ ", DoubleToString(saldo_ciclo, 2));
      FecharTudo();
      ResetarCiclo();
      return;
     }

   double ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double alvo = InpAlvoColheitaPts * _Point;

   //====================================================================
   // ETAPA 2: TELA ZERADA -> ABRE O HEDGE INICIAL (1 BUY + 1 SELL)
   //====================================================================
   if(total_vivas == 0)
     {
      ResetarCiclo();
      trade.Buy(InpLotSize, _Symbol, ask, 0, 0, "Hedge Init Buy");
      trade.Sell(InpLotSize, _Symbol, bid, 0, 0, "Hedge Init Sell");
      return;
     }

   //====================================================================
   // ETAPA 3: SUBIU 300 PTS -> VENDE/FECHA O BUY VENCEDOR E ESPERA DESCER!
   //====================================================================
   if(!ja_colheu_vencedor && ticket_buy > 0 && bid >= (open_buy + alvo))
     {
      if(PositionSelectByTicket(ticket_buy))
        {
         double ganho = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
         if(trade.PositionClose(ticket_buy))
           {
            lucro_ja_colhido   += ganho;
            ja_colheu_vencedor  = true;
            Print("🎯 [COLHEU BUY +300 PTS] Lucro guardado: US$ ", DoubleToString(ganho, 2), " | Agora esperando o preço descer!");
           }
        }
     }

   //====================================================================
   // ETAPA 4: DESCEU 300 PTS -> FECHA O SELL VENCEDOR E ESPERA SUBIR!
   //====================================================================
   else if(!ja_colheu_vencedor && ticket_sell > 0 && ask <= (open_sell - alvo))
     {
      if(PositionSelectByTicket(ticket_sell))
        {
         double ganho = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
         if(trade.PositionClose(ticket_sell))
           {
            lucro_ja_colhido   += ganho;
            ja_colheu_vencedor  = true;
            Print("🎯 [COLHEU SELL -300 PTS] Lucro guardado: US$ ", DoubleToString(ganho, 2), " | Agora esperando o preço subir!");
           }
        }
     }

   string status = !ja_colheu_vencedor ? "VIGIANDO +300 PTS P/ COLHER O VENCEDOR" : "⏳ VENCEDOR COLHIDO! ESPERANDO PREÇO VOLTAR P/ FECHAR NO AZUL";
   Comment("🟢 [HEDGE COLHE +300 PTS & ESPERA VOLTAR]\n",
           "Status: ", status, "\n",
           "Lucro Já Colhido: US$ ", DoubleToString(lucro_ja_colhido, 2), " | Perna Restante: US$ ", DoubleToString(flutuante_aberto, 2), "\n",
           "Saldo Líquido Ciclo: US$ ", DoubleToString(saldo_ciclo, 2), " (Meta Fechamento: +US$ ", InpLucroLiquidoCiclo, ")");
  }

void FecharTudo()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == magic)
       trade.PositionClose(PositionGetTicket(i));
  }
