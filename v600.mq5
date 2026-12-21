
//+------------------------------------------------------------------+
//|                                 Grid_PontoFixo_ZeroTrava_V24.mq5 |
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "24.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// 🎰 PAINEL CONFIGURÁVEL (PONTO FIXO NO PREÇO ATUAL + ZERO TRAVAMENTO)
//====================================================================
input group      "--- 1. IDENTIFICAÇÃO E JUROS COMPOSTOS ---"
input ulong      InpMagicNumber        = 20260909;   // Identificador único (mude se abrir 2 gráficos)
input double     InpBancaPorDegrau     = 50.00;      // A cada US$ 50,00 na conta, sobe +1 degrau de lote
input double     InpLoteBaseDegrau     = 0.02;       // Lote base por degrau
input double     InpLoteMaxInicio      = 0.50;       // Teto máximo seguro do lote inicial
input double     InpLoteMaxOrdem       = 2.00;       // Volume máximo permitido em uma única ordem
input bool       InpEscalarMetaComLote = true;       // Aumenta a meta de US$ proporcionalmente ao lote atual

input group      "--- 2. MOTOR DO PONTO FIXO + ESCUDO ANTI-CONGELAMENTO ---"
input int        InpMaxTotalTrades     = 40;         // Teto de ordens por ciclo (evita bola de neve infinita)
input double     InpLucroAlvoBaseUSD   = 0.15;       // Meta base para o lote 0.02 (escala junto com o lote!)
input double     InpStopMaxCicloUSD    = 25.00;      // Stop Loss máximo do ciclo (impede que fique preso!)
input int        InpMaxHorasCiclo      = 48;         // Se um ciclo durar mais de 48h sem fechar, encerra e renova!

double ponto_fixo         = 0.0;
double lote_inicial_ciclo = 0.02;
double passo_soma_ciclo   = 0.02;
double meta_alvo_ciclo    = 0.15;
double lote               = 0.02;
string chave_1            = "aberta";
string chave_2            = "fechada";
int    total_vivas        = 0;
datetime inicio_ciclo     = 0;
datetime ultima_operacao  = 0;

int OnInit() 
  { 
   trade.SetExpertMagicNumber(InpMagicNumber); 
   ResetarCiclo();
   Print("🔌 [QG-MQL5] Grid Ponto Fixo Zero-Trava V24.00 Ativado!");
   return(INIT_SUCCEEDED); 
  }

void RecalcularEscalaJurosCompostos()
  {
   double saldo_atual = AccountInfoDouble(ACCOUNT_BALANCE);
   int degraus = (int)MathFloor(saldo_atual / MathMax(InpBancaPorDegrau, 1.0));
   if(degraus < 1) degraus = 1;

   double lote_calc = NormalizeDouble(degraus * InpLoteBaseDegrau, 2);
   if(lote_calc < InpLoteBaseDegrau) lote_calc = InpLoteBaseDegrau;
   if(lote_calc > InpLoteMaxInicio)  lote_calc = InpLoteMaxInicio;

   double max_broker = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(lote_calc > max_broker) lote_calc = max_broker;

   lote_inicial_ciclo = lote_calc;
   passo_soma_ciclo   = lote_calc;

   if(InpEscalarMetaComLote && InpLoteBaseDegrau > 0)
      meta_alvo_ciclo = NormalizeDouble(InpLucroAlvoBaseUSD * (lote_inicial_ciclo / InpLoteBaseDegrau), 2);
   else
      meta_alvo_ciclo = InpLucroAlvoBaseUSD;
  }

void ResetarCiclo()
  {
   RecalcularEscalaJurosCompostos();
   ponto_fixo      = 0.0;
   chave_1         = "aberta";
   chave_2         = "fechada";
   total_vivas     = 0;
   inicio_ciclo    = 0;
   lote            = lote_inicial_ciclo;
  }

void OnTick()
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double lucro_acumulado = 0.0;
   int cont_vivas = 0;

   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
        {
         cont_vivas++;
         lucro_acumulado += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
        }
     }
   total_vivas = cont_vivas;

   //====================================================================
   // 📊 ETAPA 1: META ATINGIDA, STOP MÁXIMO OU TEMPO LIMITE -> ENCERRA!
   //====================================================================
   if(total_vivas > 0)
     {
      bool bateu_meta   = (lucro_acumulado >= meta_alvo_ciclo);
      bool bateu_stop   = (lucro_acumulado <= -MathAbs(InpStopMaxCicloUSD));
      bool violou_teto  = (total_vivas >= InpMaxTotalTrades);
      bool venceu_tempo = (inicio_ciclo > 0 && (TimeCurrent() - inicio_ciclo) >= (InpMaxHorasCiclo * 3600));

      if(bateu_meta || bateu_stop || violou_teto || venceu_tempo)
        {
         FecharTudoDestravando();
         return;
        }
     }

   //====================================================================
   // 📌 DEFINIÇÃO DO PONTO FIXO NO CENTRO DO PREÇO ATUAL (ZERO TRAVA!)
   //====================================================================
   if(total_vivas == 0 && ponto_fixo == 0.0)
     {
      RecalcularEscalaJurosCompostos();
      lote         = lote_inicial_ciclo;
      ponto_fixo   = NormalizeDouble((ask + bid) / 2.0, _Digits);
      inicio_ciclo = TimeCurrent();
     }

   if(ponto_fixo <= 0.0) return;
   if((TimeCurrent() - ultima_operacao) < 1) return;

   double proximo_lote = NormalizeDouble(lote + passo_soma_ciclo, 2);
   double max_corretora = MathMin(InpLoteMaxOrdem, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX));
   if(proximo_lote > max_corretora) proximo_lote = max_corretora;

   //====================================================================
   // 🎛️ ETAPA 2: PREÇO ACIMA DO PONTO FIXO -> VENDE (CHAVE 1)
   //====================================================================
   if(ponto_fixo < bid && chave_1 == "aberta")
     {
      if(!TemMargemLivre(ORDER_TYPE_SELL, proximo_lote, bid))
        {
         FecharTudoDestravando();
         return;
        }
      if(trade.Sell(proximo_lote, _Symbol, bid, 0, 0, "Grid PontoFixo Sell"))
        {
         lote            = proximo_lote;
         chave_1         = "fechada";
         chave_2         = "aberta";
         ultima_operacao = TimeCurrent();
        }
     }

   //====================================================================
   // 🎛️ ETAPA 3: PREÇO ABAIXO DO PONTO FIXO -> COMPRA (CHAVE 2)
   //====================================================================
   else if(ponto_fixo > ask && chave_2 == "aberta")
     {
      if(!TemMargemLivre(ORDER_TYPE_BUY, proximo_lote, ask))
        {
         FecharTudoDestravando();
         return;
        }
      if(trade.Buy(proximo_lote, _Symbol, ask, 0, 0, "Grid PontoFixo Buy"))
        {
         lote            = proximo_lote;
         chave_1         = "aberta";
         chave_2         = "fechada";
         ultima_operacao = TimeCurrent();
        }
     }

   Comment("🟢 [GRID PONTO FIXO ZERO-TRAVA V24.00 | ", _Symbol, "]\n",
           "Banca: US$ ", DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2), " | Lote Base: ", DoubleToString(lote_inicial_ciclo, 2), "\n",
           "Ponto Fixo Central: ", DoubleToString(ponto_fixo, _Digits), " | Ordens: ", total_vivas, "/", InpMaxTotalTrades, "\n",
           "Lucro Ciclo: US$ ", DoubleToString(lucro_acumulado, 2), " (Meta: +US$ ", DoubleToString(meta_alvo_ciclo, 2), " | Stop: -US$ ", InpStopMaxCicloUSD, ")");
  }

bool TemMargemLivre(ENUM_ORDER_TYPE tipo, double vol, double preco)
  {
   double margem_req = 0;
   if(OrderCalcMargin(tipo, _Symbol, vol, preco, margem_req))
     {
      if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < (margem_req * 1.3))
         return false;
     }
   return true;
  }

void FecharTudoDestravando()
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         trade.PositionClose(PositionGetInteger(POSITION_TICKET));
   ResetarCiclo();
   ultima_operacao = TimeCurrent();
  }
//+------------------------------------------------------------------+
