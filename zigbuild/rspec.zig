//! Source inventory for building R with zig build — the "what" extracted
//! from R 4.6.2's generated Makefiles (see devdocs feat-zig-build).
//! Every list mirrors the resolved SOURCES/OBJECTS variables of the
//! milestone-1 autoconf build; keep them in that order so object-link
//! order matches the make build.

/// C sources of src/main linked into libR.so (Rmain.c is the executable,
/// listed separately).
pub const main_c = [_][]const u8{
    "CommandLineArgs.c", "Rdynload.c",      "Renviron.c",     "RNG.c",
    "agrep.c",           "altclasses.c",    "altrep.c",       "apply.c",
    "arithmetic.c",      "array.c",         "attrib.c",       "bind.c",
    "builtin.c",         "character.c",     "clippath.c",     "coerce.c",
    "colors.c",          "complex.c",       "connections.c",  "context.c",
    "cum.c",             "dcf.c",           "datetime.c",     "debug.c",
    "deparse.c",         "devices.c",       "dotcode.c",      "dounzip.c",
    "dstruct.c",         "duplicate.c",     "edit.c",         "engine.c",
    "envir.c",           "errors.c",        "eval.c",         "flexiblas.c",
    "format.c",          "gevents.c",       "gram.c",         "gram-ex.c",
    "graphics.c",        "grep.c",          "identical.c",    "inlined.c",
    "inspect.c",         "internet.c",      "iosupport.c",    "lapack.c",
    "list.c",            "localecharset.c", "logic.c",        "machine.c",
    "main.c",            "mapply.c",        "mask.c",         "match.c",
    "memory.c",          "names.c",         "objects.c",      "options.c",
    "paste.c",           "patterns.c",      "platform.c",     "plot.c",
    "plot3d.c",          "plotmath.c",      "print.c",        "printarray.c",
    "printvector.c",     "printutils.c",    "qsort.c",        "radixsort.c",
    "random.c",          "raw.c",           "registration.c", "relop.c",
    "rlocale.c",         "saveload.c",      "scan.c",         "seq.c",
    "serialize.c",       "sort.c",          "source.c",       "split.c",
    "sprintf.c",         "startup.c",       "subassign.c",    "subscript.c",
    "subset.c",          "summary.c",       "sysutils.c",     "times.c",
    "unique.c",          "util.c",          "version.c",      "g_alab_her.c",
    "g_cntrlify.c",      "g_fontdb.c",      "g_her_glyph.c",
};

pub const appl_c = [_][]const u8{
    "integrate.c", "interv.c", "maxcol.c", "optim.c", "pretty.c", "uncmin.c",
};

pub const appl_f = [_][]const u8{
    "dpbfa.f", "dpbsl.f",  "dpoco.f", "dpodi.f", "dpofa.f",  "dposl.f",
    "dqrdc.f", "dqrdc2.f", "dqrls.f", "dqrsl.f", "dqrutl.f", "dsvdc.f",
    "dtrco.f", "dtrsl.f",
};

pub const nmath_c = [_][]const u8{
    "mlutils.c",    "d1mach.c",   "i1mach.c",    "fmax2.c",
    "fmin2.c",      "fprec.c",    "fround.c",    "ftrunc.c",
    "sign.c",       "fsign.c",    "imax2.c",     "imin2.c",
    "chebyshev.c",  "log1p.c",    "lgammacor.c", "gammalims.c",
    "stirlerr.c",   "bd0.c",      "gamma.c",     "lgamma.c",
    "gamma_cody.c", "beta.c",     "lbeta.c",     "polygamma.c",
    "cospi.c",      "bessel_i.c", "bessel_j.c",  "bessel_k.c",
    "bessel_y.c",   "choose.c",   "snorm.c",     "sexp.c",
    "dgamma.c",     "pgamma.c",   "qgamma.c",    "rgamma.c",
    "dbeta.c",      "pbeta.c",    "qbeta.c",     "rbeta.c",
    "dunif.c",      "punif.c",    "qunif.c",     "runif.c",
    "dnorm.c",      "pnorm.c",    "qnorm.c",     "rnorm.c",
    "dlnorm.c",     "plnorm.c",   "qlnorm.c",    "rlnorm.c",
    "df.c",         "pf.c",       "qf.c",        "rf.c",
    "dnf.c",        "dt.c",       "pt.c",        "qt.c",
    "rt.c",         "dnt.c",      "dchisq.c",    "pchisq.c",
    "qchisq.c",     "rchisq.c",   "rnchisq.c",   "dbinom.c",
    "pbinom.c",     "qbinom.c",   "rbinom.c",    "rmultinom.c",
    "dcauchy.c",    "pcauchy.c",  "qcauchy.c",   "rcauchy.c",
    "dexp.c",       "pexp.c",     "qexp.c",      "rexp.c",
    "dgeom.c",      "pgeom.c",    "qgeom.c",     "rgeom.c",
    "dhyper.c",     "phyper.c",   "qhyper.c",    "rhyper.c",
    "dnbinom.c",    "pnbinom.c",  "qnbinom.c",   "qnbinom_mu.c",
    "rnbinom.c",    "dpois.c",    "ppois.c",     "qpois.c",
    "rpois.c",      "dweibull.c", "pweibull.c",  "qweibull.c",
    "rweibull.c",   "dlogis.c",   "plogis.c",    "qlogis.c",
    "rlogis.c",     "dnchisq.c",  "pnchisq.c",   "qnchisq.c",
    "dnbeta.c",     "pnbeta.c",   "qnbeta.c",    "pnf.c",
    "pnt.c",        "qnf.c",      "qnt.c",       "ptukey.c",
    "qtukey.c",     "toms708.c",  "wilcox.c",    "signrank.c",
};

pub const tre_c = [_][]const u8{
    "regcomp.c",          "regerror.c",            "regexec.c",            "tre-ast.c", "tre-compile.c",
    "tre-match-approx.c", "tre-match-backtrack.c", "tre-match-parallel.c", "tre-mem.c", "tre-parse.c",
    "tre-stack.c",
};

pub const tzone_c = [_][]const u8{ "localtime.c", "strftime.c" };

pub const xdr_c = [_][]const u8{
    "xdr.c", "xdr_float.c", "xdr_mem.c", "xdr_stdio.c",
};

pub const unix_c = [_][]const u8{
    "Rembedded.c", "dynload.c", "system.c", "sys-unix.c", "sys-std.c", "X11.c",
};

pub const blas_f = [_][]const u8{ "blas.f", "cmplxblas.f" };
pub const blas_f90 = [_][]const u8{ "blas2.f90", "cmplxblas2.f90" };

/// libRlapack Fortran, in module-dependency order: la_constants provides
/// the .mod la_xisnan needs; both are used by the lartg/lassq routines.
pub const rlapack_f90_ordered = [_][]const u8{
    "la_constants.f90", "la_xisnan.f90", "dlassq.f90", "zlassq.f90",
    "dlartg.f90",       "zlartg.f90",
};
pub const rlapack_f = [_][]const u8{ "dlamch.f", "dlapack.f", "cmplx.f" };

/// Every name libRlapack (Rlapack.dll) exports, and nothing else (b16 T3,
/// menu 13 a): the external SUBROUTINE and FUNCTION names of the files
/// above, which `vendor lapack-names <files>` (zigbuild/tools/vendor.zig)
/// prints and build.zig checks before Rlapack links (lapackNamesCheck).
/// flang's _QQcl literals and _QM module data stay inside.
pub const rlapack_names = [_][]const u8{
    "dbbcsd_",  "dbdsdc_",       "dbdsqr_",  "ddisna_",         "dgbbrd_",   "dgbcon_",
    "dgbequ_",  "dgbequb_",      "dgbrfs_",  "dgbsv_",          "dgbsvx_",   "dgbtf2_",
    "dgbtrf_",  "dgbtrs_",       "dgebak_",  "dgebal_",         "dgebd2_",   "dgebrd_",
    "dgecon_",  "dgeequ_",       "dgeequb_", "dgees_",          "dgeesx_",   "dgeev_",
    "dgeevx_",  "dgegs_",        "dgegv_",   "dgehd2_",         "dgehrd_",   "dgejsv_",
    "dgelq2_",  "dgelqf_",       "dgels_",   "dgelsd_",         "dgelss_",   "dgelsx_",
    "dgelsy_",  "dgemqrt_",      "dgeql2_",  "dgeqlf_",         "dgeqp3_",   "dgeqpf_",
    "dgeqr2_",  "dgeqr2p_",      "dgeqrf_",  "dgeqrfp_",        "dgeqrt2_",  "dgeqrt3_",
    "dgeqrt_",  "dgerfs_",       "dgerq2_",  "dgerqf_",         "dgesc2_",   "dgesdd_",
    "dgesv_",   "dgesvd_",       "dgesvj_",  "dgesvx_",         "dgetc2_",   "dgetf2_",
    "dgetrf2_", "dgetrf_",       "dgetri_",  "dgetrs_",         "dggbak_",   "dggbal_",
    "dgges_",   "dggesx_",       "dggev_",   "dggevx_",         "dggglm_",   "dgghrd_",
    "dgglse_",  "dggqrf_",       "dggrqf_",  "dggsvd_",         "dggsvp_",   "dgsvj0_",
    "dgsvj1_",  "dgtcon_",       "dgtrfs_",  "dgtsv_",          "dgtsvx_",   "dgttrf_",
    "dgttrs_",  "dgtts2_",       "dhgeqz_",  "dhsein_",         "dhseqr_",   "disnan_",
    "dlabad_",  "dlabrd_",       "dlacn2_",  "dlacon_",         "dlacpy_",   "dladiv1_",
    "dladiv2_", "dladiv_",       "dlae2_",   "dlaebz_",         "dlaed0_",   "dlaed1_",
    "dlaed2_",  "dlaed3_",       "dlaed4_",  "dlaed5_",         "dlaed6_",   "dlaed7_",
    "dlaed8_",  "dlaed9_",       "dlaeda_",  "dlaein_",         "dlaev2_",   "dlaexc_",
    "dlag2_",   "dlags2_",       "dlagtf_",  "dlagtm_",         "dlagts_",   "dlagv2_",
    "dlahqr_",  "dlahr2_",       "dlahrd_",  "dlaic1_",         "dlaisnan_", "dlaln2_",
    "dlals0_",  "dlalsa_",       "dlalsd_",  "dlamc3_",         "dlamch_",   "dlamrg_",
    "dlaneg_",  "dlangb_",       "dlange_",  "dlangt_",         "dlanhs_",   "dlansb_",
    "dlansf_",  "dlansp_",       "dlanst_",  "dlansy_",         "dlantb_",   "dlantp_",
    "dlantr_",  "dlanv2_",       "dlapll_",  "dlapmr_",         "dlapmt_",   "dlapy2_",
    "dlapy3_",  "dlaqgb_",       "dlaqge_",  "dlaqp2_",         "dlaqps_",   "dlaqr0_",
    "dlaqr1_",  "dlaqr2_",       "dlaqr3_",  "dlaqr4_",         "dlaqr5_",   "dlaqsb_",
    "dlaqsp_",  "dlaqsy_",       "dlaqtr_",  "dlar1v_",         "dlar2v_",   "dlarf1f_",
    "dlarf1l_", "dlarf_",        "dlarfb_",  "dlarfg_",         "dlarfgp_",  "dlarft_",
    "dlarfx_",  "dlargv_",       "dlarnv_",  "dlarra_",         "dlarrb_",   "dlarrc_",
    "dlarrd_",  "dlarre_",       "dlarrf_",  "dlarrj_",         "dlarrk_",   "dlarrr_",
    "dlarrv_",  "dlarscl2_",     "dlartg_",  "dlartgp_",        "dlartgs_",  "dlartv_",
    "dlaruv_",  "dlarz_",        "dlarzb_",  "dlarzt_",         "dlas2_",    "dlascl2_",
    "dlascl_",  "dlasd0_",       "dlasd1_",  "dlasd2_",         "dlasd3_",   "dlasd4_",
    "dlasd5_",  "dlasd6_",       "dlasd7_",  "dlasd8_",         "dlasda_",   "dlasdq_",
    "dlasdt_",  "dlaset_",       "dlasq1_",  "dlasq2_",         "dlasq3_",   "dlasq4_",
    "dlasq5_",  "dlasq6_",       "dlasr_",   "dlasrt_",         "dlassq_",   "dlasv2_",
    "dlaswp_",  "dlasy2_",       "dlasyf_",  "dlatbs_",         "dlatdf_",   "dlatps_",
    "dlatrd_",  "dlatrs_",       "dlatrz_",  "dlatzm_",         "dlauu2_",   "dlauum_",
    "dopgtr_",  "dopmtr_",       "dorbdb_",  "dorcsd_",         "dorg2l_",   "dorg2r_",
    "dorgbr_",  "dorghr_",       "dorgl2_",  "dorglq_",         "dorgql_",   "dorgqr_",
    "dorgr2_",  "dorgrq_",       "dorgtr_",  "dorm2l_",         "dorm2r_",   "dormbr_",
    "dormhr_",  "dorml2_",       "dormlq_",  "dormql_",         "dormqr_",   "dormr2_",
    "dormr3_",  "dormrq_",       "dormrz_",  "dormtr_",         "dpbcon_",   "dpbequ_",
    "dpbrfs_",  "dpbstf_",       "dpbsv_",   "dpbsvx_",         "dpbtf2_",   "dpbtrf_",
    "dpbtrs_",  "dpftrf_",       "dpftri_",  "dpftrs_",         "dpocon_",   "dpoequ_",
    "dpoequb_", "dporfs_",       "dposv_",   "dposvx_",         "dpotf2_",   "dpotrf2_",
    "dpotrf_",  "dpotri_",       "dpotrs_",  "dppcon_",         "dppequ_",   "dpprfs_",
    "dppsv_",   "dppsvx_",       "dpptrf_",  "dpptri_",         "dpptrs_",   "dpstf2_",
    "dpstrf_",  "dptcon_",       "dpteqr_",  "dptrfs_",         "dptsv_",    "dptsvx_",
    "dpttrf_",  "dpttrs_",       "dptts2_",  "droundup_lwork_", "drscl_",    "dsbev_",
    "dsbevd_",  "dsbevx_",       "dsbgst_",  "dsbgv_",          "dsbgvd_",   "dsbgvx_",
    "dsbtrd_",  "dsfrk_",        "dspcon_",  "dspev_",          "dspevd_",   "dspevx_",
    "dspgst_",  "dspgv_",        "dspgvd_",  "dspgvx_",         "dsprfs_",   "dspsv_",
    "dspsvx_",  "dsptrd_",       "dsptrf_",  "dsptri_",         "dsptrs_",   "dstebz_",
    "dstedc_",  "dstegr_",       "dstein_",  "dstemr_",         "dsteqr_",   "dsterf_",
    "dstev_",   "dstevd_",       "dstevr_",  "dstevx_",         "dsycon_",   "dsyconv_",
    "dsyequb_", "dsyev_",        "dsyevd_",  "dsyevr_",         "dsyevx_",   "dsygs2_",
    "dsygst_",  "dsygv_",        "dsygvd_",  "dsygvx_",         "dsyrfs_",   "dsysv_",
    "dsysvx_",  "dsyswapr_",     "dsytd2_",  "dsytf2_",         "dsytrd_",   "dsytrf_",
    "dsytri2_", "dsytri2x_",     "dsytri_",  "dsytrs2_",        "dsytrs_",   "dtbcon_",
    "dtbrfs_",  "dtbtrs_",       "dtfsm_",   "dtftri_",         "dtfttp_",   "dtfttr_",
    "dtgevc_",  "dtgex2_",       "dtgexc_",  "dtgsen_",         "dtgsja_",   "dtgsna_",
    "dtgsy2_",  "dtgsyl_",       "dtpcon_",  "dtpmqrt_",        "dtpqrt2_",  "dtpqrt_",
    "dtprfb_",  "dtprfs_",       "dtptri_",  "dtptrs_",         "dtpttf_",   "dtpttr_",
    "dtrcon_",  "dtrevc3_",      "dtrevc_",  "dtrexc_",         "dtrrfs_",   "dtrsen_",
    "dtrsna_",  "dtrsyl_",       "dtrti2_",  "dtrtri_",         "dtrtrs_",   "dtrttf_",
    "dtrttp_",  "dtzrqf_",       "dtzrzf_",  "dzsum1_",         "ieeeck_",   "iladlc_",
    "iladlr_",  "ilaenv_",       "ilaprec_", "ilatrans_",       "ilaver_",   "ilazlc_",
    "ilazlr_",  "iparam2stage_", "iparmq_",  "izmax1_",         "zbdsqr_",   "zdrscl_",
    "zgbcon_",  "zgbequ_",       "zgbrfs_",  "zgbsv_",          "zgbsvx_",   "zgbtf2_",
    "zgbtrf_",  "zgbtrs_",       "zgebak_",  "zgebal_",         "zgebd2_",   "zgebrd_",
    "zgecon_",  "zgeequ_",       "zgees_",   "zgeev_",          "zgeevx_",   "zgehd2_",
    "zgehrd_",  "zgelq2_",       "zgelqf_",  "zgels_",          "zgelsd_",   "zgeqp3_",
    "zgeqr2_",  "zgeqrf_",       "zgerfs_",  "zgesc2_",         "zgesdd_",   "zgesv_",
    "zgesvd_",  "zgesvx_",       "zgetc2_",  "zgetf2_",         "zgetrf2_",  "zgetrf_",
    "zgetri_",  "zgetrs_",       "zggbak_",  "zggbal_",         "zgges_",    "zggev_",
    "zgghrd_",  "zgtcon_",       "zgtrfs_",  "zgtsv_",          "zgtsvx_",   "zgttrf_",
    "zgttrs_",  "zgtts2_",       "zhecon_",  "zheev_",          "zheevd_",   "zhetd2_",
    "zhetf2_",  "zhetrd_",       "zhetrf_",  "zhetri_",         "zhetrs_",   "zhgeqz_",
    "zhpcon_",  "zhpev_",        "zhptrd_",  "zhptrf_",         "zhptri_",   "zhptrs_",
    "zhseqr_",  "zlabrd_",       "zlacgv_",  "zlacn2_",         "zlacp2_",   "zlacpy_",
    "zlacrm_",  "zladiv_",       "zlaed0_",  "zlaed7_",         "zlaed8_",   "zlagtm_",
    "zlahef_",  "zlahqr_",       "zlahr2_",  "zlahrd_",         "zlals0_",   "zlalsa_",
    "zlalsd_",  "zlangb_",       "zlange_",  "zlangt_",         "zlanhe_",   "zlanhp_",
    "zlanhs_",  "zlansp_",       "zlansy_",  "zlantb_",         "zlantp_",   "zlantr_",
    "zlaqgb_",  "zlaqge_",       "zlaqhe_",  "zlaqp2_",         "zlaqps_",   "zlaqr0_",
    "zlaqr1_",  "zlaqr2_",       "zlaqr3_",  "zlaqr4_",         "zlaqr5_",   "zlarcm_",
    "zlarf1f_", "zlarf1l_",      "zlarf_",   "zlarfb_",         "zlarfg_",   "zlarft_",
    "zlarfx_",  "zlartg_",       "zlascl_",  "zlaset_",         "zlasr_",    "zlassq_",
    "zlaswp_",  "zlasyf_",       "zlatbs_",  "zlatdf_",         "zlatps_",   "zlatrd_",
    "zlatrs_",  "zlauu2_",       "zlauum_",  "zpbtf2_",         "zpbtrf_",   "zpocon_",
    "zpoequ_",  "zporfs_",       "zposv_",   "zposvx_",         "zpotf2_",   "zpotrf2_",
    "zpotrf_",  "zpotri_",       "zpotrs_",  "zppcon_",         "zpptrf_",   "zpptri_",
    "zpptrs_",  "zpstf2_",       "zpstrf_",  "zrot_",           "zrscl_",    "zspcon_",
    "zspmv_",   "zspr_",         "zsptrf_",  "zsptri_",         "zsptrs_",   "zstedc_",
    "zsteqr_",  "zsycon_",       "zsymv_",   "zsyr_",           "zsytf2_",   "zsytrf_",
    "zsytri_",  "zsytrs_",       "ztgevc_",  "ztgex2_",         "ztgexc_",   "ztgsen_",
    "ztgsy2_",  "ztgsyl_",       "ztpcon_",  "ztptri_",         "ztptrs_",   "ztrcon_",
    "ztrevc3_", "ztrevc_",       "ztrexc_",  "ztrsen_",         "ztrsna_",   "ztrsyl_",
    "ztrti2_",  "ztrtri_",       "ztrtrs_",  "zung2l_",         "zung2r_",   "zungbr_",
    "zunghr_",  "zungl2_",       "zunglq_",  "zungql_",         "zungqr_",   "zungr2_",
    "zungrq_",  "zungtr_",       "zunm2l_",  "zunm2r_",         "zunmbr_",   "zunmhr_",
    "zunml2_",  "zunmlq_",       "zunmql_",  "zunmqr_",         "zunmtr_",   "zupgtr_",
};

pub const internet_c = [_][]const u8{
    "Rhttpd.c", "Rsock.c", "internet.c", "libcurl.c", "sock.c", "sockconn.c",
};

pub const stats_c = [_][]const u8{
    "init.c",         "kmeans.c",         "ansari.c",    "bandwidths.c",
    "chisqsim.c",     "d2x2xk.c",         "fexact.c",    "kendall.c",
    "ks.c",           "line.c",           "smooth.c",    "prho.c",
    "swilk.c",        "ksmooth.c",        "loessc.c",    "monoSpl.c",
    "isoreg.c",       "Srunmed.c",        "dblcen.c",    "distance.c",
    "hclust-utils.c", "nls.c",            "rWishart.c",  "HoltWinters.c",
    "PPsum.c",        "arima.c",          "burg.c",      "filter.c",
    "mAR.c",          "pacf.c",           "starma.c",    "stl.c",
    "port.c",         "family.c",         "sbart.c",     "approx.c",
    "loglin.c",       "lowess.c",         "massdist.c",  "splines.c",
    "lm.c",           "complete_cases.c", "cov.c",       "deriv.c",
    "fft.c",          "fourier.c",        "model.c",     "optim.c",
    "optimize.c",     "integrate.c",      "random.c",    "distn.c",
    "zeroin.c",       "rcont.c",          "influence.c", "permdist.c",
};

pub const stats_f = [_][]const u8{
    "bsplvd.f", "bvalue.f",  "bvalus.f", "loessf.f", "ppr.f",    "qsbart.f",
    "sgram.f",  "sinerp.f",  "sslvrg.f", "stxwx.f",  "hclust.f", "kmns.f",
    "eureka.f", "portsrc.f", "lminfl.f",
};

pub const graphics_c = [_][]const u8{
    "init.c", "base.c", "graphics.c", "par.c", "plot.c", "plot3d.c", "stem.c",
};

/// grDevices/src/Makefile(.win) SOURCES_C, the 12 files shared by every
/// platform — compiled via one addCGroup/newPkgMod call, then a second
/// call adds the platform-specific device pair below (same "shared base
/// + platform tail via two calls" shape as tzone_c/win_tzone_c).
pub const grdevices_shared_c = [_][]const u8{
    "axis_scales.c", "chull.c",    "devices.c", "init.c",  "stubs.c",     "colors.c",
    "clippath.c",    "patterns.c", "mask.c",    "group.c", "devPicTeX.c", "devPS.c",
};

/// unix-only: the cairo/quartz graphics devices.
pub const grdevices_cairo_c = [_][]const u8{ "devCairo.c", "devQuartz.c" };

/// Windows-only: devWindows.c (the actual "windows" graphics device) +
/// winbitmap.c (png/jpeg/tiff bitmap I/O) — replace unix's
/// devCairo.c/devQuartz.c pair above.
pub const win_grdevices_c = [_][]const u8{ "devWindows.c", "winbitmap.c" };

pub const grid_c = [_][]const u8{
    "clippath.c", "gpar.c",     "grid.c",     "just.c",  "layout.c",  "mask.c",
    "matrix.c",   "path.c",     "register.c", "state.c", "typeset.c", "unit.c",
    "util.c",     "viewport.c",
};

pub const methods_c = [_][]const u8{
    "do_substitute_direct.c", "init.c",  "methods_list_dispatch.c", "slot.c",
    "class_support.c",        "tests.c", "utils.c",
};

pub const parallel_c = [_][]const u8{ "init.c", "rngstream.c", "fork.c" };

pub const splines_c = [_][]const u8{"splines.c"};

pub const tools_c = [_][]const u8{
    "text.c",    "init.c", "Rmd5.c",      "md5.c",    "signals.c", "install.c",
    "getfmts.c", "http.c", "gramLatex.c", "gramRd.c", "pdscan.c",  "Rsha256.c",
    "sha256.c",
};

pub const utils_c = [_][]const u8{
    "init.c", "io.c", "size.c", "sock.c", "stubs.c", "utils.c", "hashtab.c",
};

/// Windows utils/src/Makefile.win SOURCES_C adds 5 windows/*.c files
/// (dataentry/dialogs/registry/util/widgets) on top of the shared set
/// above (`utils_c`) — build.zig's own Windows call site references
/// `rspec.utils_c` directly for the shared part, matching how
/// `tzone_c`/`win_tzone_c` already do it.
pub const win_utils_windows_c = [_][]const u8{
    "dataentry.c", "dialogs.c", "registry.c", "util.c", "widgets.c",
};

/// full variant only (src/library/tcltk/src/Makefile.in SOURCES_C, unix
/// build — excludes tcltk_win.c).
pub const tcltk_c = [_][]const u8{ "init.c", "tcltk.c", "tcltk_unix.c" };

/// Windows (src/library/tcltk/src/Makefile.win SOURCES_C): tcltk_win.c
/// in place of tcltk_unix.c.
pub const win_tcltk_c = [_][]const u8{ "init.c", "tcltk.c", "tcltk_win.c" };

/// Public API headers installed to R_HOME/include (src/include/Makefile.in
/// SRC_HEADERS; OBJ_HEADERS Rconfig.h/Rmath.h/Rversion.h are generated).
pub const public_headers = [_][]const u8{
    "R.h", "Rdefines.h", "Rembedded.h", "Rinternals.h", "Rinterface.h",
};

/// R front-end scripts copied verbatim from src/scripts into R_HOME/bin.
/// Not config: R CMD config is rzig's (patch 0010, feat-config-rzig).
pub const scripts_s = [_][]const u8{
    "BATCH", "COMPILE", "INSTALL", "LINK",    "REMOVE", "Rd2pdf", "Rdconv",
    "Rdiff", "Rprof",   "SHLIB",   "Stangle", "Sweave", "build",  "check",
};

/// Scripts generated by @VAR@ substitution from src/scripts/*.in.
pub const scripts_b = [_][]const u8{
    "Rcmd", "javareconf", "mkinstalldirs", "pager", "rtags",
};

/// All base packages, in R_PKGS_BASE order (share/make/vars.mk).
pub const pkgs_base = [_][]const u8{
    "base",    "tools", "utils",   "grDevices", "graphics", "stats",    "datasets",
    "methods", "grid",  "splines", "stats4",    "tcltk",    "compiler", "parallel",
};

// ----------------------------------------------------------------------
// Windows (F6): gnuwin32 has no config.status, so these lists come from
// a ground-truth extraction off kappa's own already-built gnuwin32
// objdir (see FINALIZATION.md F6.1a) — Makefile.win SOURCES/OBJECTS
// variables read directly, not guessed. Per F6.0's CLI-only scoping
// decision, only what R.dll/Rblas.dll/Rlapack.dll/Rgraphapp.dll/
// Riconv.dll/Rscript.exe need — no Rgui.exe/Rterm.exe/Rcmd.exe/etc.
// main_c/appl_c/nmath_c/tre_c/tzone_c/xdr_c above are reused as-is —
// R.dll links the exact same objects unix does for those groups.
// ----------------------------------------------------------------------

/// src/gnuwin32/*.c — R.dll's own required core (console/GUI plumbing
/// baked in architecturally, gnuwin32 has no seam to drop it — F6.0).
pub const win_gnuwin32_c = [_][]const u8{
    "console.c",     "dos_wglob.c", "dynload.c", "editor.c",
    "embeddedR.c",   "extra.c",     "opt.c",     "pager.c",
    "preferences.c", "psignal.c",   "rhome.c",   "rt_complete.c",
    "rui.c",         "run.c",       "shext.c",   "sys-win32.c",
    "system.c",
};

/// src/extra/graphapp/*.c — Rgraphapp.dll, R.dll's required link-time
/// dependency (not prunable — F6.0). All files, gnuwin32 has no partial
/// build (Makefile.win uses `$(wildcard *.c)`).
pub const win_graphapp_c = [_][]const u8{
    "arith.c",    "array.c",    "bitmaps.c", "buttons.c",  "clipboard.c",
    "context.c",  "controls.c", "cursors.c", "dialogs.c",  "drawing.c",
    "drawtext.c", "events.c",   "fonts.c",   "gbuttons.c", "gdraw.c",
    "gif.c",      "gimage.c",   "gmenus.c",  "image.c",    "init.c",
    "menus.c",    "metafile.c", "objects.c", "printer.c",  "rgb.c",
    "status.c",   "stdimg.c",   "strings.c", "tooltips.c", "windows.c",
};

/// src/extra/intl/*.c — Windows' own bundled gettext (a third distinct
/// NLS story: linux gets it free from glibc, macOS needs -lintl +
/// CoreFoundation, Windows needs this compiled). Exact Makefile.win
/// SOURCES list — several more .c files exist in the directory
/// (intl-compat.c, printf-args.c, vasnprintf.c, etc.) but are NOT in
/// SOURCES and are not compiled (likely #included by printf.c/gettext.c,
/// matching trio's compat.o/trio.o #include pattern below).
pub const win_intl_c = [_][]const u8{
    "bindtextdom.c",  "dcgettext.c",  "dgettext.c",   "gettext.c",
    "finddomain.c",   "loadmsgcat.c", "textdomain.c", "l10nflist.c",
    "explodename.c",  "dcigettext.c", "dcngettext.c", "dngettext.c",
    "ngettext.c",     "plural.c",     "plural-exp.c", "langprefs.c",
    "localcharset.c", "localename.c", "printf.c",     "osdep.c",
    "hash-string.c",
};

/// src/extra/trio/*.c — printf-family replacement MinGW needs. Only 2
/// files actually compiled; trionan.c/triostr.c are #included by trio.c.
pub const win_trio_c = [_][]const u8{ "compat.c", "trio.c" };

/// src/extra/win_iconv/*.c — Riconv.dll (R's own bundled iconv; built
/// from source rather than risking an ABI/symbol mismatch substituting
/// conda's libiconv, since R.dll calls this specific `Riconv`-prefixed
/// API — see F6.0).
pub const win_iconv_c = [_][]const u8{"win_iconv.c"};

/// src/gnuwin32/getline/*.c — console line-editing/history (`gl.a` in the
/// real Makefile); console.c calls wgl_hist_next/prev/histadd from
/// wc_history.c, and getline.c is built alongside it in the same archive.
pub const win_getline_c = [_][]const u8{ "getline.c", "wc_history.c" };

/// src/extra/tzone/*.c — Windows adds registryTZ.c (registry-based TZ
/// lookup) on top of the unix SOURCES (localtime.c, strftime.c, reused from
/// rspec.tzone_c); real Makefile.win: `CSOURCES = localtime.c registryTZ.c
/// strftime.c`.
pub const win_tzone_c = [_][]const u8{"registryTZ.c"};

/// src/main/mkdtemp.c — Windows-only mkdtemp() substitute (POSIX 2008
/// function MSVCRT/UCRT don't provide); not part of unix's main_c list
/// since glibc/macOS libc already have a native mkdtemp.
pub const win_mkdtemp_c = [_][]const u8{"mkdtemp.c"};

/// src/modules/lapack's Fortran on Windows: the same files in the same
/// order as unix's, so one list serves both. (Makefile.win's
/// `dlamch-FFLAGS = -ffloat-store` is for non-LLVM compilers only; flang
/// compiles every platform.)
pub const win_lapack_f90_ordered = rlapack_f90_ordered;
pub const win_lapack_f = rlapack_f;
/// modules/lapack.dll (the loadable module, unix's mod_lapack equivalent)
/// is just Lapack.c — "flexiblas not supported on Windows" per
/// Makefile.win, so no flexiblas.c counterpart here.
pub const win_lapack_module_c = [_][]const u8{"Lapack.c"};
