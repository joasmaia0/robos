
//+------------------------------------------------------------------+
//|                              Grid_MultiGatilhos_30Centavos_V25.mq5|
//|                                           Engenheiro Chefe QG    |
//+------------------------------------------------------------------+
#property copyright "Engenheiro Chefe QG - 2026"
#property version   "25.00"
#property strict

#include <Trade\Trade.mqh>
CTrade trade;

//====================================================================
// 🎰 PAINEL CONFIGURÁVEL (MALHA DE GATILHOS A CADA US$ 0,30 NO PREÇO)
//====================================================================
input group      "--- 1. IDENTIFICAÇÃO E JUROS COMPOSTOS ---"
input ulong      InpMagicBase          = 20262500;   // Magic Base (usa +0 até +29 para cada linha da malha)
input double     InpBancaPorDegrau     = 50.00;      // A cada US$ 50,00 na conta, sobe +1 degrau de lote
input double     InpLoteBaseDegrau     = 0.01;       // Lote base por degrau (0.01 recomendado p/ malha múltipla)
input double     InpLoteMaxInicio      = 0.20;       // Teto máximo do lote inicial por linha
input double     InpLoteMaxOrdem       = 1.00;       // Volume máximo permitido em uma única ordem
input bool       InpEscalarMetaComLote = true;       // Escala a meta proporcionalmente ao lote

input group      "--- 2. MALHA DE GATILHOS NO GRÁFICO ---"
input int        InpEspacoGatilhosPts  = 30;         // Distância entre gatilhos (30 pts = US$ 0,30 na cotação BTCUSD)
input int        InpMaxLinhasAtivas    = 10;         // Máximo de gatilhos operando simultaneamente (máx 30)
input int        InpMaxOrdensPorLinha  = 15;         // Máximo de ordens acumuladas dentro de cada gatilho
input double     InpLucroAlvoLinhaUSD  = 0.10;       // Meta de lucro para fechar e reiniciar o gatilho (US$)

input group      "--- 3. ESCUDO GLOBAL DA CONTA ---"
input double     InpStopGlobalUSD      = 25.00;      // Fecha todas as linhas se o flutuante total atingir -US$ 25,00
input int        InpMaxHorasLinha      = 24;         // Renova gatilho preso após 24h

#define MAX_SLOTS 30

struct SlotGatilho
  {
   bool     ativo;
   double   preco_linha;
   double   lote_atual;
   double   lote_base;
   double   passo_soma;
   double   meta_usd;
   int      chave;          // 1 = pronto p/ Vender acima | 2 = pronto p/ Comprar abaixo
   datetime inicio;
   datetime ultima_op;
  };

SlotGatilho slots[MAX_SLOTS];
datetime    ultimo_stop_global = 0;

int OnInit()
  {
   for(int s = 0; s < MAX_SLOTS; s++)
      ResetarSlot(s);
   Print("🔌 [QG-MQL5] Malha Multi-Gatilhos V25.00 Ativada! Espaçamento: ", InpEspacoGatilhosPts, " pts.");
   return(INIT_SUCCEEDED);
  }

void ResetarSlot(int s)
  {
   slots[s].ativo       = false;
   slots[s].preco_linha = 0.0;
   slots[s].lote_atual  = 0.0;
   slots[s].lote_base   = 0.0;
   slots[s].passo_soma  = 0.0;
   slots[s].meta_usd    = 0.0;
   slots[s].chave       = 1;
   slots[s].inicio      = 0;
   slots[s].ultima_op   = 0;
  }

void CalcularEscalaSlot(int s)
  {
   double saldo = AccountInfoDouble(ACCOUNT_BALANCE);
   int degraus = (int)MathFloor(saldo / MathMax(InpBancaPorDegrau, 1.0));
   if(degraus < 1) degraus = 1;

   double l_calc = NormalizeDouble(degraus * InpLoteBaseDegrau, 2);
   if(l_calc < InpLoteBaseDegrau) l_calc = InpLoteBaseDegrau;
   if(l_calc > InpLoteMaxInicio)  l_calc = InpLoteMaxInicio;

   slots[s].lote_base  = l_calc;
   slots[s].passo_soma = l_calc;
   slots[s].lote_atual = l_calc;

   if(InpEscalarMetaComLote && InpLoteBaseDegrau > 0)
      slots[s].meta_usd = NormalizeDouble(InpLucroAlvoLinhaUSD * (l_calc / InpLoteBaseDegrau), 2);
   else
      slots[s].meta_usd = InpLucroAlvoLinhaUSD;
  }

void OnTick()
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double mid = NormalizeDouble((ask + bid) / 2.0, _Digits);
   double passo_grade = MathMax(InpEspacoGatilhosPts, 1) * _Point;

   // 1. Audita o flutuante global de todas as linhas da malha
   double flutuante_global = 0.0;
   int ordens_por_slot[MAX_SLOTS];
   double lucro_por_slot[MAX_SLOTS];
   ArrayInitialize(ordens_por_slot, 0);
   ArrayInitialize(lucro_por_slot, 0.0);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetSymbol(i) == _Symbol)
        {
         ulong m = PositionGetInteger(POSITION_MAGIC);
         if(m >= InpMagicBase && m < (InpMagicBase + MAX_SLOTS))
           {
            int idx = (int)(m - InpMagicBase);
            double res = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + PositionGetDouble(POSITION_COMMISSION);
            ordens_por_slot[idx]++;
            lucro_por_slot[idx] += res;
            flutuante_global    += res;
           }
        }
     }

   // Escudo Global: se a soma de todas as linhas cair até -InpStopGlobalUSD, zera tudo
   if(flutuante_global <= -MathAbs(InpStopGlobalUSD))
     {
      Print("🛑 [STOP GLOBAL MALHA] Perda total atingiu US$ ", DoubleToString(flutuante_global, 2), ". Zerando malha!");
      for(int s = 0; s < MAX_SLOTS; s++)
         FecharSlot(s);
      ultimo_stop_global = TimeCurrent();
      return;
     }

   if((TimeCurrent() - ultimo_stop_global) < 30) return;
      // 2. Verifica cada gatilho ativo: encerra e reinicia imediatamente ao bater a meta!
      
   int linhas_ativas = 0;
   for(int s = 0; s < MAX_SLOTS; s++)
     {
      if(ordens_por_slot[s] > 0)
        {
         slots[s].ativo = true;
         linhas_ativas++;

         bool bateu_meta  = (lucro_por_slot[s] >= slots[s].meta_usd && slots[s].meta_usd > 0);
         bool estourou    = (ordens_por_slot[s] >= InpMaxOrdensPorLinha);
         bool venceu_hora = (slots[s].inicio > 0 && (TimeCurrent() - slots[s].inicio) >= (InpMaxHorasLinha * 3600));

         if(bateu_meta || estourou || venceu_hora)
           {
            double ponto_reinicio = slots[s].preco_linha;
            FecharSlot(s);
            linhas_ativas--;

            // Se ganhou no ponto, já deixa o gatilho rearmado imediatamente no mesmo ponto!
            if(bateu_meta && ponto_reinicio > 0)
              {
               slots[s].ativo       = true;
               slots[s].preco_linha = ponto_reinicio;
               slots[s].inicio      = TimeCurrent();
               CalcularEscalaSlot(s);
               linhas_ativas++;
              }
           }
        }
      else if(slots[s].ativo)
        {
         linhas_ativas++;
        }
     }

   // 3. Cria novos gatilhos na grade a cada US$ 0,30 (InpEspacoGatilhosPts) onde ainda não existe linha
   double nivel_grade = NormalizeDouble(MathRound(mid / passo_grade) * passo_grade, _Digits);
   int limite_linhas  = MathMin(InpMaxLinhasAtivas, MAX_SLOTS);

   if(linhas_ativas < limite_linhas && !ExisteLinhaPerto(nivel_grade, passo_grade * 0.8))
     {
      for(int s = 0; s < MAX_SLOTS; s++)
        {
         if(!slots[s].ativo && ordens_por_slot[s] == 0)
           {
            slots[s].ativo       = true;
            slots[s].preco_linha = nivel_grade;
            slots[s].chave       = 1;
            slots[s].inicio      = TimeCurrent();
            CalcularEscalaSlot(s);
            linhas_ativas++;
            break;
           }
        }
     }

   // 4. Executa a lógica de cruzamento (Vende acima / Compra abaixo) em cada gatilho ativo
   double max_vol_broker = MathMin(InpLoteMaxOrdem, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX));

   for(int s = 0; s < MAX_SLOTS; s++)
     {
      if(!slots[s].ativo || slots[s].preco_linha <= 0) continue;
      if((TimeCurrent() - slots[s].ultima_op) < 1) continue;

      double prox_lote = NormalizeDouble(slots[s].lote_atual + slots[s].passo_soma, 2);
      if(prox_lote > max_vol_broker) prox_lote = max_vol_broker;

      trade.SetExpertMagicNumber(InpMagicBase + s);

      // Preço acima da linha do gatilho -> Vende (Chave 1)
      if(bid > slots[s].preco_linha && slots[s].chave == 1)
        {
         if(TemMargemLivre(ORDER_TYPE_SELL, prox_lote, bid))
           {
            if(trade.Sell(prox_lote, _Symbol, bid, 0, 0, "Malha_S" + IntegerToString(s)))
              {
               slots[s].lote_atual = prox_lote;
               slots[s].chave      = 2;
               slots[s].ultima_op  = TimeCurrent();
              }
           }
        }
      // Preço abaixo da linha do gatilho -> Compra (Chave 2)
      else if(ask < slots[s].preco_linha && slots[s].chave == 2)
        {
         if(TemMargemLivre(ORDER_TYPE_BUY, prox_lote, ask))
           {
            if(trade.Buy(prox_lote, _Symbol, ask, 0, 0, "Malha_S" + IntegerToString(s)))
              {
               slots[s].lote_atual = prox_lote;
               slots[s].chave      = 1;
               slots[s].ultima_op  = TimeCurrent();
              }
           }
        }
     }

   Comment("🟢 [MALHA MULTI-GATILHOS V25.00 | ", _Symbol, "]\n",
           "Gatilhos Ativos na Malha: ", linhas_ativas, " / ", limite_linhas, " (Passo: ", InpEspacoGatilhosPts, " pts)\n",
           "Banca: US$ ", DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2), " | Flutuante Global: US$ ", DoubleToString(flutuante_global, 2), " (Stop Global: -US$ ", InpStopGlobalUSD, ")");
  }

bool ExisteLinhaPerto(double preco, double tolerancia)
  {
   for(int s = 0; s < MAX_SLOTS; s++)
      if(slots[s].ativo && MathAbs(slots[s].preco_linha - preco) < tolerancia)
         return true;
   return false;
  }

void FecharSlot(int s)
  {
   ulong m_alvo = InpMagicBase + s;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
      if(PositionGetSymbol(i) == _Symbol && PositionGetInteger(POSITION_MAGIC) == m_alvo)
         trade.PositionClose(PositionGetInteger(POSITION_TICKET));
   ResetarSlot(s);
  }

bool TemMargemLivre(ENUM_ORDER_TYPE tipo, double vol, double preco)
  {
   double margem_req = 0;
   if(OrderCalcMargin(tipo, _Symbol, vol, preco, margem_req))
      if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < (margem_req * 1.5))
         return false;
   return true;
  }
//+------------------------------------------------------------------+
   
