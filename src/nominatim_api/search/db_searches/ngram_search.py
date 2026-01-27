# SPDX-License-Identifier: GPL-3.0-or-later
#
# This file is part of Nominatim. (https://nominatim.org)
#
# Copyright (C) 2025 by the Nominatim developer community.
# For a full list of authors see the git log.
"""
Implementation of search using n-gram substring matching.
"""
from typing import List

import sqlalchemy as sa

from . import base
from ...typing import SaExpression, SaBind
from ...types import SearchDetails, Bbox
from ...sql.sqlalchemy_types import Geometry
from ...connection import SearchConnection
from ... import results as nres


LIMIT_PARAM: SaBind = sa.bindparam('limit')
MIN_RANK_PARAM: SaBind = sa.bindparam('min_rank')
MAX_RANK_PARAM: SaBind = sa.bindparam('max_rank')
NEAR_PARAM: SaBind = sa.bindparam('near', type_=Geometry)
NEAR_RADIUS_PARAM: SaBind = sa.bindparam('near_radius')


class NgramSearch(base.AbstractSearch):
    """ Search using n-gram substring matching for partial/incomplete queries.
    """
    SEARCH_PRIO = 3

    def __init__(self, penalty: float, query_text: str) -> None:
        super().__init__(penalty)
        self.query_text = query_text.lower()

    async def lookup(self, conn: SearchConnection,
                     details: SearchDetails) -> nres.SearchResults:
        """ Find results for the search in the database using n-gram matching.
        """
        # First, get place_ids from n-gram table
        t_ngram = sa.table('place_ngrams',
                           sa.column('place_id'),
                           sa.column('ngram'))

        # Generate n-grams from query (trigrams by default)
        ngram_size = 3
        query_ngrams = self._generate_ngrams(self.query_text, ngram_size)

        if not query_ngrams:
            return nres.SearchResults()

        # Count matching n-grams per place_id
        ngram_matches = sa.select(
            t_ngram.c.place_id,
            sa.func.count().label('match_count')
        ).where(
            t_ngram.c.ngram.in_(query_ngrams)
        ).group_by(
            t_ngram.c.place_id
        ).having(
            sa.func.count() >= max(1, len(query_ngrams) // 2)  # At least half of n-grams must match
        ).order_by(
            sa.desc(sa.text('match_count'))
        ).limit(100).cte('ngram_matches')

        # Now join with placex to get full place details
        t = conn.t.placex

        sql = base.select_placex(t).join(
            ngram_matches, t.c.place_id == ngram_matches.c.place_id
        )

        if details.geometry_output:
            sql = base.add_geometry_columns(sql, t.c.geometry, details)

        # Calculate penalty based on match count (defensive check for division by zero)
        penalty: SaExpression = sa.literal(self.penalty)
        if len(query_ngrams) > 0:
            penalty -= (ngram_matches.c.match_count / sa.literal(float(len(query_ngrams)))) * 0.5

        # Apply filters
        sql = sql.where(t.c.linked_place_id == None)\
                 .where(t.c.indexed_status == 0)

        if details.excluded:
            sql = sql.where(base.exclude_places(t))

        if details.min_rank > 0:
            sql = sql.where(sa.or_(t.c.address_rank >= MIN_RANK_PARAM,
                                   t.c.search_rank >= MIN_RANK_PARAM))
        if details.max_rank < 30:
            sql = sql.where(sa.or_(t.c.address_rank <= MAX_RANK_PARAM,
                                   t.c.search_rank <= MAX_RANK_PARAM))

        if details.layers is not None:
            sql = sql.where(base.filter_by_layer(t, details.layers))

        # Apply geographic filters
        sql = base.filter_by_area(sql, t, details)

        # Order by match quality and importance
        if details.near is not None:
            sql = sql.add_columns((-t.c.centroid.ST_Distance(NEAR_PARAM))
                                  .label('importance'))
            sql = sql.order_by(sa.desc(sa.text('importance')))
        else:
            importance_expr = sa.case(
                (t.c.importance > 0, t.c.importance),
                else_=0.40001-(sa.cast(t.c.search_rank, sa.Float())/75)
            )
            sql = sql.add_columns(importance_expr.label('importance'))
            sql = sql.order_by(penalty - importance_expr)

        sql = sql.add_columns(penalty.label('accuracy'))\
                 .order_by(sa.text('accuracy'))

        sql = sql.limit(LIMIT_PARAM)

        bind_params = {
            'limit': details.max_results,
            'min_rank': details.min_rank,
            'max_rank': details.max_rank,
            'excluded': details.excluded,
            'near': details.near,
            'near_radius': details.near_radius,
            'viewbox': details.viewbox,
        }

        results = nres.SearchResults()
        for row in await conn.execute(sql, bind_params):
            result = nres.create_from_placex_row(row, nres.SearchResult)
            result.bbox = Bbox.from_wkb(row.bbox)
            result.accuracy = row.accuracy
            results.append(result)

        return results

    def _generate_ngrams(self, text: str, n: int) -> List[str]:
        """ Generate n-grams from the input text.
        """
        # Remove extra whitespace and split
        text = ' '.join(text.split())

        if len(text) < n:
            return [text] if text else []

        ngrams = set()
        # Generate n-grams from the full text (including spaces)
        for i in range(len(text) - n + 1):
            ngram = text[i:i+n]
            if ngram.strip():  # Only include n-grams that aren't all whitespace
                ngrams.add(ngram)

        return list(ngrams)
