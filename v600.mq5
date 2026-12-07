//+------------------------------------------------------------------+
//|                                Hedge_Colheita_300_EsperaVoltar.mq5|
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "1.20"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// PAINEL CONFIGURÁVEL (ABRE HEDGE -> COLHE VENCEDOR -> ESPERA VOLTAR)
//====================================================================
input double InpLotSize           = 0.01;  // Lote fixo em cada ponta do Hedge
input int    InpAlvoColheitaPts   = 300;   // Pontos para fechar o vencedor e esperar voltar (300)
input double InpLucroLiquidoCiclo = 1.00;  // Fecha a perna restante ao bater esse lucro líquido (US$)
input double InpStopMaxCicloUSD   = 30.00; // Stop Loss máximo de emergência do ciclo (US$)
input bool   InpBloquearFDS       = true;  // Bloquear Sábado e Domingo
input int    InpHoraInicioSegunda = 14;    // Início Segunda (14h MT5 = 09h00 Brasil)
input int    InpHoraFimSexta      = 22;    // Bloqueio Sexta (22h MT5 = 17h00 Brasil)

ulong    magic = 20261206;
double   lucro_ja_colhido   = 0.0;
bool     ja_colheu_vencedor = false;
datetime ultima_tentativa   = 0;

int OnInit()
  {
   trade.SetExpertMagicNumber(magic);
   ResetarCiclo();
   Print("🔌 [QG-MQL5] Hedge Colheita & Espera Voltar V1.20 Ativado!");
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

   // Bloqueio de Fim de Semana e Segunda até o horário configurado
   if((InpBloquearFDS && (t.day_of_week == 0 || t.day_of_week == 6)) ||
      (t.day_of_week == 1 && t.hour < InpHoraInicioSegunda))
     {
      Comment("⏸️ [AGUARDANDO ABERTURA SEGUNDA]\nPregão liberado segunda a partir das ", InpHoraInicioSegunda, "h servidor.");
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
      ultima_tentativa = TimeCurrent();
      return;
     }

   //====================================================================
   // ETAPA 1: JÁ COLHEU O VENCEDOR E ESPEROU VOLTAR -> FECHA TUDO NO LUCRO!
   //====================================================================
   if(ja_colheu_vencedor && total_vivas > 0 && saldo_ciclo >= InpLucroLiquidoCiclo)
     {
      Print("💰 [RETORNO CONCLUÍDO!] Lucro Líquido do Ciclo: US$ ", DoubleToString(saldo_ciclo, 2));
      FecharTudo();
      ResetarCiclo();
      ultima_tentativa = TimeCurrent();
      return;
     }

   double ask  = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid  = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double alvo = InpAlvoColheitaPts * _Point;

   //====================================================================
   // ETAPA 2: TELA ZERADA -> ABRE HEDGE INICIAL COM TRAVA ANTI-METRALHADORA (30s)
   //====================================================================
   if(total_vivas == 0 && (TimeCurrent() - ultima_tentativa) >= 30)
     {
      ultima_tentativa = TimeCurrent();
      ResetarCiclo();
      
      double margem_req = 0;
      if(OrderCalcMargin(ORDER_TYPE_BUY, _Symbol, InpLotSize, ask, margem_req))
        {
         if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < (margem_req * 2.2))
           {
            Comment("⚠️ [MARGEM INSUFICIENTE] Aguardando saldo livre para abrir o par Hedge.");
            return;
           }
        }

      trade.Buy(InpLotSize, _Symbol, ask, 0, 0, "Hedge Init Buy");
      trade.Sell(InpLotSize, _Symbol, bid, 0, 0, "Hedge Init Sell");
      return;
     }

   //====================================================================
   // ETAPA 3: SUBIU ALVO -> FECHA O BUY VENCEDOR E ESPERA DESCER!
   //====================================================================
   if(!ja_colheu_vencedor && ticket_buy > 0 && bid >= (open_buy + alvo) && (TimeCurrent() - ultima_tentativa) >= 5)
     {
      ultima_tentativa = TimeCurrent();
      if(PositionSelectByTicket(ticket_buy))
        {
         double ganho = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
         if(trade.PositionClose(ticket_buy))
           {
            lucro_ja_colhido  += ganho;
            ja_colheu_vencedor = true;
            Print("🎯 [COLHEU BUY] Lucro guardado: US$ ", DoubleToString(ganho, 2), " | Aguardando recuo!");
           }
        }
     }

   //====================================================================
   // ETAPA 4: DESCEU ALVO -> FECHA O SELL VENCEDOR E ESPERA SUBIR!
   //====================================================================
   else if(!ja_colheu_vencedor && ticket_sell > 0 && ask <= (open_sell - alvo) && (TimeCurrent() - ultima_tentativa) >= 5)
     {
      ultima_tentativa = TimeCurrent();
      if(PositionSelectByTicket(ticket_sell))
        {
         double ganho = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
         if(trade.PositionClose(ticket_sell))
           {
            lucro_ja_colhido  += ganho;
            ja_colheu_vencedor = true;
            Print("🎯 [COLHEU SELL] Lucro guardado: US$ ", DoubleToString(ganho, 2), " | Aguardando recuo!");
           }
        }
     }

   string status = !ja_colheu_vencedor ? "VIGIANDO ALVO P/ COLHER O VENCEDOR" : "⏳ VENCEDOR COLHIDO! ESPERANDO PREÇO VOLTAR P/ FECHAR NO AZUL";
   Comment("🟢 [HEDGE COLHE & ESPERA VOLTAR V1.20]\n",
           "Status: ", status, "\n",
           "Lote: ", InpLotSize, " | Alvo Colheita: ", InpAlvoColheitaPts, " pts\n",
           "Lucro Já Colhido: US$ ", DoubleToString(lucro_ja_colhido, 2), " | Perna Restante: US$ ", DoubleToString(flutuante_aberto, 2), "\n",
           "Saldo Líquido Ciclo: US$ ", DoubleToString(saldo_ciclo, 2), " (Meta Fechamento: +US$ ", InpLucroLiquidoCiclo, ")");
  }

void FecharTudo()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == magic)
       trade.PositionClose(PositionGetTicket(i));
  }
//+------------------------------------------------------------------+
