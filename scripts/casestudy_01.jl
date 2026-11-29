# a = 1;
# using Pkg
# Pkg.activate(".")
# Pkg.update("EpiEconShocks")
# Pkg.instantiate()
# Pkg.status("EpiEconShocks")

#PACKAGES USED
using CSV
using XLSX
using DataFrames
using NamedArrays
using Dates
using StatsBase
using Random
using Trapz
using EpiEconShocks
using Distributions
using Plots, StatsPlots

# PARAMETERS
#population by age in 2024 scaled to total population (https://www.ons.gov.uk/peoplepopulationandcommunity/populationandmigration/populationestimates/datasets/populationestimatesforukenglandandwalesscotlandandnorthernireland)
N_TOT = 66930425; #total population (via email)
N_AGE = [3574156, 3978857, 4204852, 4126585, 4166255,
    4548970, 4796627, 4775770, 4529122, 4093384,
    4420093, 4616723, 4288377, 3572657, 3096754, 2901851, 1840390, 1124778, 625236] .*
        (N_TOT ./ 69281437);

#workforce by sector in 2024 scaled to total population (https://data-explorer.oecd.org/vis?df[ds]=DisseminateFinalDMZ&df[id]=DSD_NAMAIN10%40DF_TABLE7&df[ag]=OECD.SDD.NAD&dq=A.AUT...EMP....PS...&lom=LASTNPERIODS&lo=5&to[TIME_PERIOD]=false)
N_WORK = [
    358891, 53525, 2445007, 131789, 201530, 2141882, 4532352, 1644253, 2412496, 1492821,
    1110370, 629758, 2975812, 2734434, 1567856, 2723349, 4545941, 963524, 889977, 57176]' .*
         (N_TOT ./ 69281437);
#unemployment rate in 2025 Q4 (https://www.ons.gov.uk/employmentandlabourmarket/peopleinwork/employmentandemployeetypes/datasets/summaryoflabourmarketstatistics)
P_UNEM = 0.052;
#unemployment rate in 2025 Q4 (https://www.ons.gov.uk/employmentandlabourmarket/peopleinwork/employmentandemployeetypes/datasets/summaryoflabourmarketstatistics)
P_UNEM = 0.052;

#furloughed workforce by sector at any time 2020-2021 (https://www.ons.gov.uk/employmentandlabourmarket/peopleinwork/employmentandemployeetypes/datasets/characteristicsofpeoplewhohavebeenfurloughedintheuk) 
P_FURL = [0.134, 0.209, 0.357, 0.209, 0.209, 0.397, 0.382, 0.216, 0.692, 0.216,
    0.232, 0.232, 0.232, 0.232, 0.069, 0.174, 0.117, 0.556, 0.345, 0.345]';

#population of school-children
N_SCHC = sum(N_AGE[1:3]);
#ratio of population of workforce to adults
EMP_POP = sum(N_WORK) / sum(N_AGE[5:end]);

#home-working workforce by sector in 2023 (https://www.ons.gov.uk/employmentandlabourmarket/peopleinwork/employmentandemployeetypes/articles/whoarethehybridworkers/2024-11-11)
A_WFH = [0.154, 0.154, 0.154, 0.154, 0.154, 0.14, 0.198, 0.112, 0.061, 0.769,
    0.769, 0.4, 0.604, 0.273, 0.273, 0.472, 0.2, 0.193, 0.098, 0.098]';

#household consumption expenditure by sector in 2022 (https://www.oecd.org/en/data/datasets/input-output-tables.html)
E_HHC = [28978.715, 4717.879, 360055.722, 55604.819, 17992.213,
    7976.728, 231374.941, 43813.051, 82393.223, 70985.688,
    113279.043, 373852.584, 16552.634, 41389.457, 10245.339,
    56213.19, 48317.408, 40611.289, 44670.928, 2893.169]';

#infection avoidance by sector from Pangollo scaled from population of NY Metro to UK           
PHI_ECO = 0.01 * (19216182.0 / N_TOT) .*
          [0, 0, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0]';

# SIMULATION AND CLOSURE DATES
SIM_END = Date(2025, 11, 25); #end of exercise
SIM_BEG = SIM_END - Day(90);

scen    = "mitigated";
closure_date_01 = Date(2025, 10, 10);
closure_date_02 = Date(2025, 10, 31);
#closure_date_01 = Date(2030, 10, 10);
#closure_date_02 = Date(2030, 10, 31);

# READ IN EPI DATA
datadir = "data/raw/casestudy_01";
# df_tsdp = CSV.read(joinpath(datadir, "tsdp_mitigated.csv"), DataFrame);
# df_tsdw = CSV.read(joinpath(datadir, "tsdw_mitigated.csv"), DataFrame);
# df_tsdc = CSV.read(joinpath(datadir, "tsdc_mitigated.csv"), DataFrame);
df_tsdp = CSV.read(joinpath(datadir, "tsdp_$(scen).csv"), DataFrame);
df_tsdw = CSV.read(joinpath(datadir, "tsdw_$(scen).csv"), DataFrame);
df_tsdc = CSV.read(joinpath(datadir, "tsdc_$(scen).csv"), DataFrame);

filter!(:date => x -> SIM_BEG <= x <= SIM_END, df_tsdp);
filter!(:date => x -> SIM_BEG <= x <= SIM_END, df_tsdw);
filter!(:date => x -> SIM_BEG <= x <= SIM_END, df_tsdc);

wts  = N_WORK[18:20]/sum(N_WORK[18:20]);
cols = [:prev_mldi, :prev_sevi, :occupancy_hosp, :deaths]
df18 = df_tsdw[df_tsdw.sector .== 18, :]
df_new = df_tsdw[df_tsdw.sector .< 18, :]
for (s, w) in zip(18:20, wts)
    dfs = copy(df18)
    dfs.sector .= s
    for c in cols
        dfs[!, c] = round.(Int, df18[!, c] .* w)
    end
    append!(df_new, dfs)
end
sort!(df_new, [:date, :sector])
df_tsdw = df_new;

# DEFINE ECON SHOCKS
t = Dates.value.(df_tsdp.date);

# TODO: add to EpiEconShocks
function compute_avl(P_FURL, A_WFH, PHI_ECO)

    #relative productivity of workers who are mildly symptomatic
    A_MILD = 0.50 .* A_WFH;
    #relative productivity of workers who are caregiving to mildly symptomatic
    A_CARE = 0.50 .* A_WFH;

    l_notill = reshape(
                1 .- (((1 .- A_MILD[df_tsdw.sector]) .* df_tsdw.prev_mldi .+ df_tsdw.prev_sevi .+ df_tsdw.occupancy_hosp .+ df_tsdw.deaths)./ N_WORK[df_tsdw.sector]),
                :, length(P_FURL));
    l_notcar = 1 .-
               EMP_POP .* (((1 .- A_CARE) .* df_tsdc.prev_mldi .+ df_tsdc.prev_sevi .+
                 df_tsdc.occupancy_hosp) ./ sum(N_WORK));
    l_notecl = 1 .- P_FURL .* (closure_date_02 .<= df_tsdp.date .<= SIM_END); 
    l_notscl = 1 .-
               EMP_POP .* (1 .- A_WFH) .* (N_SCHC ./ sum(N_WORK)) .*
               (closure_date_01 .<= df_tsdc.date .<= SIM_END);

    l_avl = l_notill .* l_notcar .* l_notecl .* l_notscl;
    c_avl = exp.(-PHI_ECO .* [0; diff(df_tsdp.deaths)]);

    l_avlcum = trapz(t, l_avl')' ./ (t[end] - t[1]);
    c_avlcum = trapz(t, c_avl')' ./ (t[end] - t[1]);

    return l_avlcum, c_avlcum
end

l_avldist, c_avldist = compute_avl(P_FURL, A_WFH, PHI_ECO);

# #write dataframe of outputs
outdir = "data/outputs/casestudy_01/";

# GTAP: RUN BASELINE AND IMPOSE SHOCKS
#generate initial model from GTAP 11 data in `data/raw/gtap11`
datadir_gtap = "data/raw/gtap11/";
model = EpiEconShocks.ModelInit.initial_gtap_model(datadir_gtap, roi = "gbr");

#note: this needs to be explained better and generalised if possible
Wl = zeros(20, 10);
Wc = zeros(20, 10);
G = ([1, 2], [3], [4, 5], [6], [7], [8], [9],
    [10, 11, 12, 13, 14], [15, 16, 17], [18, 19, 20]);

for (i, g) in enumerate(G)
    Wl[g, i] = N_WORK[g] ./ sum(N_WORK[g]);
    Wc[g, i] = E_HHC[g] ./ sum(E_HHC[g]);
end

l_avlagg = l_avldist * Wl;
c_avlagg = c_avldist * Wc;



### TEST SIMULATIONS

shock_order = ["allprimary", "manufac", "utilities", "constr", "retail", "transport", "hosp", "ict_prof_serv", "pubadm", "arts_rec_other"]
uk_sectors = NamedArray(reshape(vec(l_avlagg), :, 1), (shock_order, ["gbr"]))

σ = vec(Array(model.parameters["esubva"][shock_order, ["gbr"]]));
a_lab = NamedArray(zeros(2, 10, 1), (["skilled labour", "unskilled labour"], shock_order, ["gbr"]));
a_lab["skilled labour", :, "gbr"]   .= vec(uk_sectors) .^ ((σ .- 1) ./ σ);
a_lab["unskilled labour", :, "gbr"] .= vec(uk_sectors) .^ ((σ .- 1) ./ σ);

# 1. Your current tm run in the new form: should match the old result exactly
test1 = shock_gtap(model, [ParameterShock("tm", (shock_order, ["gbr"]), uk_sectors)]);

# 2. Paper-style: double UK hospitality productivity
test2 = shock_gtap(model, [ParameterShock("γ_qintva", (["hosp"], ["gbr"]), 2.0)]);

# 3. Three dimensions: labour-only productivity shock in every UK sector
test3 = shock_gtap(model, [ParameterShock("α_qfe", (["skilled labour", "unskilled labour"], shock_order, ["gbr"]), a_lab)]);

# 4. Route-specific: export tax power on UK manufactures sent to ROW up 10%
test4 = shock_gtap(model, [ParameterShock("txs", (["manufac"], ["gbr"], ["row"]), 1.1)]);

# 5. Endogenous target: should print a warning
test5 = shock_gtap(model, [ParameterShock("qpa", (["hosp"], ["gbr"]), 0.9)]);

# 6. Multiple variable shocks
test6 = shock_gtap(model, [ParameterShock("tm", (shock_order, ["gbr"]), uk_sectors), ParameterShock("tpd", (shock_order, ["gbr"]), uk_sectors)]);

# 7. Shock every element of variable
test7 = shock_gtap(model, [ParameterShock("γ_qintva", (:, :), 2.0)]);



### PLOTTING

function plot_gtap(model, test)
    d0, d1 = model.data, test.data
    reg, acts, marg = model.sets["reg"], model.sets["acts"], model.sets["marg"]

    gdp = 100 .* vec(Array(compare_gtaps(model, test).delta_gdp))

    parts = [hcat(
        vec(sum(replace(Array(d["qpa"] .* d0["ppa"]), NaN => 0.0), dims = 1)),
        vec(sum(replace(Array(d["qia"] .* d0["pia"]), NaN => 0.0), dims = 1)),
        vec(sum(replace(Array(d["qga"] .* d0["pga"]), NaN => 0.0), dims = 1)),
        vec(sum(replace(Array(d["qxs"] .* d0["pfob"]), NaN => 0.0), dims = (1, 3))) .+
            vec(sum(Array(d0["pds"][marg, :]) .* Array(d["qst"]), dims = 1)),
        vec(sum(replace(Array(d["qxs"] .* d0["pcif"]), NaN => 0.0), dims = (1, 2)))
    ) for d in (d0, d1)]
    dparts = 100 .* (parts[2] ./ parts[1] .- 1)

    gva = [Array(d0["po"] .* d["qo"]) .-
           dropdims(sum(replace(Array(d0["pfa"] .* d["qfa"]), NaN => 0.0), dims = 1), dims = 1) for d in (d0, d1)]
    exports = [dropdims(sum(replace(Array(d["qxs"] .* d0["pfob"]), NaN => 0.0), dims = 3), dims = 3) for d in (d0, d1)]

    sector = [
        ("Real GVA by sector (%)", 100 .* (gva[2] ./ gva[1] .- 1)),
        ("Household consumption by commodity (%)", 100 .* (Array(d1["qpa"]) ./ Array(d0["qpa"]) .- 1)),
        #("Investment by commodity (%)", 100 .* (Array(d1["qia"]) ./ Array(d0["qia"]) .- 1)),
        ("Government consumption by commodity (%)", 100 .* (Array(d1["qga"]) ./ Array(d0["qga"]) .- 1)),
        ("Exports by commodity (%)", 100 .* (exports[2] ./ exports[1] .- 1)),
        ("Domestic market price by commodity (%)", 100 .* (Array(d1["pds"]) ./ Array(d0["pds"]) .- 1))
    ]

    panels = [
        bar(reg, gdp; title = "Real GDP (%)", legend = false),
        groupedbar(permutedims(dparts); xticks = (1:5, ["C", "I", "G", "X", "M"]),
                   label = permutedims(reg), title = "Real GDP components (%)"),
        [groupedbar(replace(m, NaN => 0.0, Inf => 0.0, -Inf => 0.0);
                    xticks = (1:length(acts), acts), xrotation = 30,
                    label = permutedims(reg), title = t) for (t, m) in sector]...
    ]

    return plot(panels...; layout = @layout([a b; c; d; e; f; g; h]),
                size = (1200, 2600), left_margin = 10Plots.mm, bottom_margin = 8Plots.mm)
end

plot_gtap(model, test4)



### OLD

# function run_gtap(l_shock_uk, l_shock_row, c_shock_uk, c_shock_row)

#     labour_shock      = ParameterShock("tm",  shock_order, NamedArray(hcat(l_shock_row', l_shock_uk'), (shock_order, model.sets["reg"])))
#     consumption_shock = ParameterShock("qpa", shock_order, NamedArray(hcat(c_shock_row', c_shock_uk'), (shock_order, model.sets["reg"])))

#     return shock_gtap(model, [labour_shock, consumption_shock])
# end

# #test: shocking UK only: BE CAREFUL WITH WEIRD JULIA HERE
# l_shock_uk  = l_avlagg;
# c_shock_uk  = ones(1,10);
# l_shock_row = ones(1,10);
# c_shock_row = ones(1,10);

# #@time begin
# test = run_gtap(l_shock_uk, l_shock_row, c_shock_uk, c_shock_row);
# #end
# comp = compare_gtaps(model, test);

# # PLOTTING: SAVE SHOCKS
# #write dataframe of schocks over time
# A_MILD = 0.50 .* A_WFH;
# A_CARE = 0.50 .* A_WFH;
# l_notill = 1 .- (((1 .- A_MILD) .* df_tsdw.prev_mldi .+ df_tsdw.prev_sevi .+
#             df_tsdw.occupancy_hosp .+ df_tsdw.deaths) ./ sum(N_WORK));
# l_notcar = 1 .-
#         EMP_POP .* (((1 .- A_CARE) .* df_tsdc.prev_mldi .+ df_tsdc.prev_sevi .+
#             df_tsdc.occupancy_hosp) ./ sum(N_WORK));
# l_notecl = 1 .- 0.75.*P_FURL .* (closure_date_02 .<= df_tsdw.date .<= SIM_END);
# l_notscl = 1 .-
#         EMP_POP .* (1 .- A_WFH) .* (N_SCHC ./ sum(N_WORK)) .*
#         (closure_date_01 .<= df_tsdc.date .<= SIM_END);

# l_avl = l_notill .* l_notcar .* l_notecl .* l_notscl;
# c_avl = exp.((-0.0075 .* PHI_ECO ./ 0.01) .* [0; diff(df_tsdp.deaths)]);

# l_avlaggt = sum(l_avl .* (N_WORK ./ sum(N_WORK)), dims = 2);
# c_avlaggt = c_avl[:,7];

# df_times = DataFrame(times     = Date.(Dates.UTD.(t)),
#                      wf_pcred  = vec(100 .* (l_avlaggt .- 1)),
#                      ccf_pcred = 100 .* (c_avlaggt .- 1));
# CSV.write(joinpath(outdir, "shock_times.csv"), df_times);

# #distribution 
# nsamples = 1000;
# l_avldist = zeros(nsamples, length(N_WORK));
# c_avldist = zeros(nsamples, length(N_WORK));

# # set seed to preserve outputs
# Random.seed!(1);

# for i in 1:nsamples
#     rv_furl = rand(Uniform(0.5, 1.0));
#     rv_wfh = rand(Gamma(30, 1/30));
#     rv_phi = rand(Gamma(30, 0.0075/30));

#     l_avlcum,
#     c_avlcum = compute_avl(rv_furl .* P_FURL, min.(rv_wfh .* A_WFH, 1.0), rv_phi .*
#                                                                           PHI_ECO ./ 0.01);

#     l_avldist[i, :] = l_avlcum;
#     c_avldist[i, :] = c_avlcum;
# end

# #write dataframe of shock samples
# df_samples = DataFrame(samples    = 1:nsamples,
#                        wf_pcred   = vec(100 .* (sum(l_avldist .* (N_WORK ./ sum(N_WORK)), dims = 2) .- 1)),
#                        ccf_pcred  = 100 .* (c_avldist[:,7] .- 1),
#                        lf_pcred   = vec(l_shock),
#                        cagg_pcred = vec(c_shock)); 
# CSV.write(joinpath(outdir, "shock_samples.csv"), df_samples);

#run GTAP model with shocks for same scenarios as NIGEM
# NOTE: need fn `compare_gtaps` with `model` initial model as baseline
# to get delta GDP
# output_pess = run_gtap(quantile(l_avlagg, [0.025])[begin],
#     quantile.(eachcol(c_avlagg), 0.025));
# output_cent = run_gtap(quantile(l_avlagg, [0.500])[begin],
#     quantile.(eachcol(c_avlagg), 0.500));
# output_opti = run_gtap(quantile(l_avlagg, [0.975])[begin],
#     quantile.(eachcol(c_avlagg), 0.975));

# #distribution of outcomes
# n_iter = 100;
# gdpl = zeros(n_iter, 1);

# for i in 1:n_iter
#     l_shock = rand(l_avlagg);
#     c_shock = rand.(eachcol(c_avlagg));

#     output = run_gtap(l_shock, c_shock);

#     # NOTE: need new fn `compare_gtaps`
#     # can be indexed by name, is NamedArray
#     delta_gdp = compare_gtaps(model, output)
#     gdpl[i] = - delta_gdp["gbr"] * 100;
# end

# df_gpdl = DataFrame(gdpl = gdpl);
# CSV.write(joinpath(outdir, "GTAP.csv"), df_gpdl);

# #outputs
# dgdp      = 100 .* comp.delta_gdp;
# #dqinv     = 100 .* ((test.data["qinv"] .- model.data["qinv"]) ./ model.data["qinv"]); # % investment change
# #dyp       = 100 .* ((test.data["yp"] .- model.data["yp"]) ./ model.data["yp"]);         # % household consumption change
# dqgdp_sector = transpose(100 .* ((test.data["qgd"] .- model.data["qgd"]) ./ model.data["qgd"]));  # % GVA volume change by sector
# #dpgdp_sector = transpose(100 .* ((test.data["pgd"] .- model.data["pgd"]) ./ model.data["pgd"]));  # % GVA price change by sector

# countries = names(model.data["y"])[1];

# colnames = Symbol[];
# vals = Float64[];

# for c in countries
#     push!(colnames, Symbol("dgdp_", c))
#     push!(vals, dgdp[c])

#     for s in names(dqgdp_sector, 2)
#         push!(colnames, Symbol("dqgdp_", c, "_", s))
#         push!(vals, dqgdp_sector[c, s])
#     end
# end

# df = DataFrame(permutedims(vals), colnames);

# CSV.write(joinpath(outdir, "GTAP_$(scen).csv"), df);

# # NIGEM: AGGREGATE AND SAVE SHOCKS 
# l_avlagg = sum(l_avldist .* (N_WORK ./ sum(N_WORK)), dims = 2);
# c_avlagg = sum(c_avldist .* (E_HHC ./ sum(E_HHC)), dims = 2);

# l_avlagg = l_avlagg .* (1 - P_UNEM);

# l_shock = 100 .* (l_avlagg .- 1);
# c_shock = 100 .* (c_avlagg .- 1);

# df_shocks = DataFrame(quarter = collect(1:size(l_shock, 2)),
#     UKLFWA_pess = quantile(l_shock, [0.025]),
#     UKLFWA_cent = quantile(l_shock, [0.500]),
#     UKLFWA_opti = quantile(l_shock, [0.975]),
#     UKC_pess = quantile(c_shock, [0.025]),
#     UKC_cent = quantile(c_shock, [0.500]),
#     UKC_opti = quantile(c_shock, [0.975]));
# CSV.write(joinpath(outdir, "NIGEM.csv"), df_shocks);